use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

# Azure Database for PostgreSQL logs archived to a storage account through
# Diagnostic Settings (PostgreSQLLogs category, JSON Lines, PT1H.json).
# The message property holds the full log line with the log_line_prefix,
# the detail property holds the DETAIL message (ex: bind parameters).
# See https://github.com/darold/pgbadger/issues/752

my $LOG    = 't/fixtures/azure_diag_settings.log';
my $PREFIX = '%m [%p]: [%l-1] xact=%x,user=%u,db=%d,client=%h, app=%a';
my $dir    = tempdir(CLEANUP => 1);

sub run_report
{
	my ($name, @opts) = @_;
	my $out = File::Spec->catfile($dir, "$name.txt");
	my $ret = system($^X, 'pgbadger', '-q', '--no-fork', '--tempdir', $dir,
		'--pid-file', File::Spec->catfile($dir, "$name.pid"),
		'-x', 'text', '-o', $out, @opts, $LOG);
	open(my $fh, '<', $out) or return ($ret, '');
	my $report = do { local $/; <$fh> };
	close($fh);
	return ($ret, $report);
}

# Format auto-detection with the log_line_prefix
my ($ret, $report) = run_report('auto', '-p', $PREFIX);
is($ret, 0, 'generate report with format auto-detection');
like($report, qr/^Number of queries: 4$/m, 'all queries are found');
like($report, qr/^Total query duration: 269(?:\.656)?ms$/m, 'total query duration');
like($report, qr/^Number of events: 1$/m, 'error is found');
like($report, qr/^Total number of sessions: 2$/m, 'sessions are found');
like($report, qr/^Number temporary files: 1$/m, 'temporary file is found');
like($report, qr/database: dalibo, user: robin, remote: 10\.0\.0\.5, app: psql, bind query: yes - SELECT \* FROM customers WHERE country = 'FR' AND phone = '0201752211';/,
	'log_line_prefix information and bind parameters from the detail property');
like($report, qr/SELECT relname\n\tFROM pg_class\n\tWHERE relname = 'pg_proc';/, 'multi-line query');
like($report, qr/ERROR:  duplicate key value violates unique constraint "orders_pkey"/, 'escaped double quotes in message');
like($report, qr/Detail: Key \(id\)=\(1\) already exists\./, 'error detail');
like($report, qr/^\t23505\t\t1\t100\.00%$/m, 'SQLSTATE from sqlerrcode');

# Explicit jsonlog format gives the same result
my ($ret2, $report2) = run_report('jsonlog', '-f', 'jsonlog', '-p', $PREFIX);
is($ret2, 0, 'generate report with -f jsonlog');
like($report2, qr/^Number of queries: 4$/m, 'all queries are found with -f jsonlog');

# Without the log_line_prefix the json properties are used
my ($ret3, $report3) = run_report('noprefix');
is($ret3, 0, 'generate report without log_line_prefix');
like($report3, qr/^Number of queries: 4$/m, 'all queries are found without log_line_prefix');
like($report3, qr/bind query: yes - SELECT \* FROM customers WHERE country = 'FR' AND phone = '0201752211';/,
	'message is extracted without log_line_prefix');

done_testing();
