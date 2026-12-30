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
like(html_text("$tmp/cut.log"), qr/CREATE TABLE app\.account \(.*<\/html>\s*$/s, 'truncated entry in HTML');

# The SQL formatter fails at the end of the first statement
open(my $log, '>', "$tmp/function.log") or die $!;
print $log "2026-12-26 17:07:04.955 EAT [58977]: user=postgres,db=postgres,app=psql,client=[local] LOG:  AUDIT: SESSION,1,1,DDL,CREATE FUNCTION,FUNCTION,public.one(),CREATE FUNCTION one() RETURNS text LANGUAGE sql AS 'SELECT format(\$\$one\$\$)',<not logged>\n";
print $log "2026-12-26 17:07:05.955 EAT [58977]: user=postgres,db=postgres,app=psql,client=[local] LOG:  AUDIT: SESSION,2,1,DDL,CREATE VIEW,VIEW,public.two,CREATE VIEW two AS SELECT format(\$\$two\$\$),<not logged>\n";
close($log);
$out = html_text("$tmp/function.log");
like($out, qr/CREATE FUNCTION one\s*\(\)\s+RETURNS text\s+LANGUAGE sql\s+AS '\s*SELECT\s+format\(\$\$one\$\$\).*<\/html>\s*$/s, 'statement without semicolon in HTML');
like($out, qr/CREATE VIEW two AS\s*\n\s*SELECT\s+format\(\$\$two\$\$\)/, 'next statement is formatted in HTML');

# HTML report and options
my $html = `perl pgbadger -q -x html -o - $logs{'stderr'}`;
like($html, qr/id="menu-audit"/, 'Audit menu');
like($html, qr/id="audit-slide"/, 'Audit report');
like($html, qr/&lt;REDACTED&gt;/, 'hidden password');
$html = `perl pgbadger -q -x html -o - -p '%t [%p]: ' t/fixtures/begin_end.log`;
unlike($html, qr/"(?:menu-audit|audit-slide)"/, 'no Audit menu without pgAudit');
$html = `perl pgbadger -q --disable-audit -x html -o - $logs{'stderr'}`;
unlike($html, qr/"(?:menu-audit|audit-slide)"/, '--disable-audit in HTML');
$html = `perl pgbadger -q --audit-only -x html -o - $logs{'stderr'}`;
is(join(',', $html =~ /class="slide[^"]*" id="([a-z]+)-slide"/g), 'info,audit', '--audit-only in HTML');

$out = `perl pgbadger -q --disable-audit -x txt -o - $logs{'stderr'}`;
unlike($out, qr/pgAudit/, '--disable-audit in text');
$out = `perl pgbadger -q --audit-only -x txt -o - $logs{'stderr'}`;
like($out, qr/^Number of audited statements: 18$/m, '--audit-only in text');
unlike($out, qr/^Number of queries/m, 'nothing else with --audit-only');
$out = `perl pgbadger -q --audit-journal 2 -x txt -o - $logs{'stderr'}`;
like($out, qr/^Last 2 of 7$/m, '--audit-journal');
like($out, qr/^\tREVOKE auditor FROM alice;$/m, 'last entries are kept');
unlike($out, qr/^\tGRANT auditor TO alice;$/m, 'first entries are removed');
`perl pgbadger -q --audit-only --disable-audit -o $tmp/x.html $logs{'stderr'} 2>&1`;
isnt($?, 0, '--audit-only and --disable-audit are exclusive');

# JSON output
$out = `perl pgbadger -q -x json -o - $logs{'stderr'}`;
like($out, qr/"audit_info":\{"/, 'pgAudit data in JSON');
$out = `perl pgbadger -q --disable-audit -x json -o - $logs{'stderr'}`;
unlike($out, qr/"audit_info"/, '--disable-audit in JSON');
$out = `perl pgbadger -q --audit-only -x json -o - $logs{'stderr'}`;
unlike($out, qr/"overall_stat"/, '--audit-only in JSON');

# Names must be escaped
`perl -pe 's/user=alice/user=<script>x/' t/fixtures/pgaudit.log > $tmp/xss.log`;
$html = `perl pgbadger -q --audit-only -x html -o - -p '$prefix' $tmp/xss.log`;
unlike($html, qr/<script>x/, 'names are escaped');

done_testing();

# HTML report without its tags, except for the last one
sub html_text
{
	my $file = shift;

	my $html = `perl pgbadger -q -x html -o - -p '$prefix' $file`;
	$html =~ s/<(?!\/html>)[^>]*>//g;
	return $html;
}
