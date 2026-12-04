use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

# PostgreSQL logs read from the systemd journal with --journalctl must be
# autodetected without -f:
#   - stderr captured by journald (Debian postgresql@.service sets
#     SyslogIdentifier=postgresql@%i, no syslog sequence number), the
#     journal timestamp, host and identifier are removed and the lines are
#     parsed as stderr, systemd messages about the service are skipped.
#   - log_destination = syslog, parsed as syslog2 with ident postgres.
# The fixtures are "journalctl -u postgresql@17-main.service -o short-iso"
# outputs with log_line_prefix = '%m [%p] %q%u@%d '. The journalctl command
# is replaced by a command printing the fixture, the options appended by
# pgbadger (--output, --since) are ignored.

my $dir = tempdir(CLEANUP => 1);

sub journal_cmd
{
	my $file = shift;
	return "sh -c 'cat $file' journalctl";
}

sub run_report
{
	my ($name, @opts) = @_;
	my $out = File::Spec->catfile($dir, "$name.txt");
	my $ret = system($^X, 'pgbadger', '-q', '--no-fork', '--tempdir', $dir,
		'--pid-file', File::Spec->catfile($dir, "$name.pid"), '-x', 'text', '-o', $out, @opts);
	open(my $fh, '<', $out) or return ($ret, '');
	my $report = do { local $/; <$fh> };
	close($fh);
	return ($ret, $report);
}

sub check_report
{
	my ($name, $report, $with_users) = @_;
	like($report, qr/^Number of queries: 3$/m, "$name: queries are found");
	like($report, qr/^Number of events: 2$/m, "$name: errors are found");
	like($report, qr/^Total number of sessions: 2$/m, "$name: sessions are found");
	like($report, qr/^Number temporary files: 1$/m, "$name: temporary file is found");
	# the syslog parser removes the leading tabulation of continuation lines
	like($report, qr/ - SELECT id, total\n\t?FROM orders\n\t?WHERE customer_id = 42\n\t?ORDER BY id;/, "$name: multi-line query");
	like($report, qr/ERROR:  relation "invoices" does not exist at character 15\n--\n\t- Date: 2026-12-04 07:01:04\n\t\tStatement: SELECT \* FROM invoices;/,
		"$name: statement of the error");
	like($report, qr/database: shop, user: app(?:, app: psql)? - SELECT count\(\*\) FROM orders;/, "$name: database and user") if ($with_users);
	unlike($report, qr/postgresql\@17-main\[|systemd|Started|-- Boot/, "$name: no journal wrapper or systemd message");
}

# stderr captured by journald, without and with log_line_prefix
my ($ret, $report) = run_report('stderr', '--journalctl', journal_cmd('t/fixtures/journal_stderr.log'));
is($ret, 0, 'journal stderr: generate report without -f');
check_report('journal stderr', $report, 0);
($ret, $report) = run_report('stderr_prefix', '-p', '%m [%p] %q%u@%d ', '--journalctl', journal_cmd('t/fixtures/journal_stderr.log'));
is($ret, 0, 'journal stderr with prefix: generate report');
check_report('journal stderr with prefix', $report, 1);

# --ident given at command line is used to filter lines
($ret, $report) = run_report('ident_bad', '--ident', 'postgres', '--journalctl', journal_cmd('t/fixtures/journal_stderr.log'));
like($report, qr/^Number of queries: 0$/m, 'journal stderr: lines of other identifiers are skipped with --ident');

# log_destination = syslog in the journal
($ret, $report) = run_report('syslog', '-p', '%m [%p] %q%u@%d ', '--journalctl', journal_cmd('t/fixtures/journal_syslog.log'));
is($ret, 0, 'journal syslog: generate report without -f');
check_report('journal syslog', $report, 1);

# journal saved to a file, short-iso and short (syslog like) outputs
($ret, $report) = run_report('file_iso', 't/fixtures/journal_stderr.log');
is($ret, 0, 'journal file short-iso: generate report');
check_report('journal file short-iso', $report, 0);
my $short = File::Spec->catfile($dir, 'journal_short.log');
open(my $in, '<', 't/fixtures/journal_stderr.log') or die $!;
open(my $o, '>', $short) or die $!;
while (my $l = <$in>) {
	$l =~ s/^2026-12-04T(\d\d:\d\d:\d\d)\+01:00/Dec 04 $1/;
	print $o $l;
}
close($in);
close($o);
($ret, $report) = run_report('file_short', $short);
is($ret, 0, 'journal file short: generate report');
check_report('journal file short', $report, 0);

# No entry in the journal, ex: no new entries since last incremental run
my $empty = File::Spec->catfile($dir, 'empty.log');
open($o, '>', $empty) or die $!;
print $o "-- No entries --\n";
close($o);
($ret, $report) = run_report('empty', '--journalctl', journal_cmd($empty));
is($ret, 0, 'empty journal: no error');

# Incremental mode, the second run must not count the entries twice
my $outdir = File::Spec->catdir($dir, 'incr');
mkdir($outdir);
foreach my $run (1, 2)
{
	is(system($^X, 'pgbadger', '-q', '--no-fork', '--tempdir', $dir, '--pid-file', File::Spec->catfile($dir, "incr.pid"),
		'--incremental', '-O', $outdir, '--journalctl', journal_cmd('t/fixtures/journal_stderr.log')), 0, "incremental run $run");
}
my $day = File::Spec->catfile($outdir, '2026', '12', '04', 'index.html');
open(my $fh, '<', $day) or die "can not open $day: $!";
my $html = do { local $/; <$fh> };
close($fh);
like($html, qr{<span class="figure">3</span> <span class="figure-label">Number of queries</span>}, 'incremental: queries are not counted twice');

done_testing();
