use Test::More;
use File::Temp qw(tempdir);

# Logs of PostgreSQL 16 with the pgAudit extension. The audited statements
# hold strings that look like messages of PostgreSQL and lines to continue.

my $prefix = '%m [%p]: user=%u,db=%d,app=%a,client=%h ';
my %logs = (
	'stderr' => "-p '$prefix' t/fixtures/pgaudit.log",
	'stderr, log_statement_once' => "-p '$prefix' t/fixtures/pgaudit_once.log",
	'stderr without prefix' => "-f stderr t/fixtures/pgaudit.log",
	'syslog' => "-f syslog -p '$prefix' t/fixtures/pgaudit_syslog.log",
	'jsonlog' => "t/fixtures/pgaudit.json",
);
$logs{'csvlog'} = "t/fixtures/pgaudit.csv" if (eval { require Text::CSV_XS; 1 });

foreach my $name (sort keys %logs)
{
	my $out = `perl pgbadger -q --disable-type -x txt -o - $logs{$name} 2>&1`;

	# Only the statements timed by log_duration are counted
	my ($count) = $out =~ /^Number of queries: (\d+)$/m;
	is($count, 18, "$name: audit entries are not queries");
	unlike($out, qr/still waiting for approval/, "$name: audit entries are not events");
	unlike($out, qr/(?:SESSION|OBJECT),\d+,\d+,/i, "$name: no raw audit entry in the report");
	like($out, qr/permission denied for table/, "$name: errors are still reported");

	# The entries of a statement are counted once, same result for all formats
	like($out, qr/^Number of audited statements: 18$/m, "$name: number of statements");
	like($out, qr/^Number of audited substatements: 19$/m, "$name: number of substatements");
	unlike($out, qr/^Number of truncated entries/m, "$name: all entries are complete");
	like($out, qr/^alice - READ: 3, WRITE: 3, FUNCTION: 1$/m, "$name: classes per user");
	like($out, qr/^1\) postgres - TABLE app\.account - READ: 3, WRITE: 3$/m, "$name: relations");
	like($out, qr/^\tCREATE TABLE 2$/m, "$name: sequences and indexes are not commands");
	like($out, qr/ - CREATE ROLE\n\tCREATE ROLE alice LOGIN PASSWORD <REDACTED>$/m, "$name: role journal");
	like($out, qr/^\tCREATE TABLE app\.account \(\s+id serial primary key,\s+name text\s+\);$/m, "$name: multi-line statement");
	like($out, qr/user: alice, .* - must be owner of table account\n\tDROP TABLE app\.account;$/m, "$name: refused statement");
}

# Binary files are merged
my $tmp = tempdir('pgbadger_pgaudit_XXXX', TMPDIR => 1, CLEANUP => 1);
`perl pgbadger -q -o $tmp/1.bin $logs{'stderr'}`;
`perl pgbadger -q -o $tmp/2.bin $logs{'jsonlog'}`;
my $out = `perl pgbadger -q -f binary -x txt -o - $tmp/1.bin $tmp/2.bin`;
like($out, qr/^Number of audited statements: 36$/m, 'binary files are merged');
is(scalar(() = $out =~ /PASSWORD <REDACTED>/g), 2, 'journals are merged');

# A closing quote is missing in the last entry
open(my $in, '<', 't/fixtures/pgaudit.log') or die $!;
open(my $cut, '>', "$tmp/cut.log") or die $!;
while (<$in>)
{
	print $cut $_;
	last if (/CREATE TABLE app\.account/);
}
close($cut);
$out = `perl pgbadger -q -x txt -o - -p '$prefix' $tmp/cut.log`;
like($out, qr/^Number of truncated entries: 1$/m, 'truncated entry');
like($out, qr/^\tCREATE TABLE app\.account \($/m, 'truncated entry is reported');

done_testing();
