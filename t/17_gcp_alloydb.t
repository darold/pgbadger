use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

# Google Cloud Logging export of AlloyDB / CloudSQL PostgreSQL logs: json
# array pretty-printed on multiple lines (Logs Explorer download, gcloud
# logging read --format=json) or one entry per line (log sink). The
# textPayload holds the log line, keys order is not fixed, DETAIL and
# STATEMENT are separate entries and AlloyDB adds the source code location
# after the error level.
# See https://github.com/darold/pgbadger/issues/762

my $PREFIX = '%m [%p]: [%l-1] db=%d,user=%u ';
my $dir    = tempdir(CLEANUP => 1);

sub run_report
{
	my ($name, $log, @opts) = @_;
	my $out = File::Spec->catfile($dir, "$name.txt");
	my $ret = system($^X, 'pgbadger', '-q', '--no-fork', '--tempdir', $dir,
		'--pid-file', File::Spec->catfile($dir, "$name.pid"),
		'-x', 'text', '-o', $out, @opts, $log);
	open(my $fh, '<', $out) or return ($ret, '');
	my $report = do { local $/; <$fh> };
	close($fh);
	return ($ret, $report);
}

foreach my $t (['pretty', 't/fixtures/alloydb_pretty.json', '-p', $PREFIX],
		['lines', 't/fixtures/alloydb_lines.json', '-p', $PREFIX],
		['pretty_jsonlog', 't/fixtures/alloydb_pretty.json', '-f', 'jsonlog', '-p', $PREFIX],
		['pretty_noprefix', 't/fixtures/alloydb_pretty.json'])
{
	my ($name, $log, @opts) = @$t;
	my ($ret, $report) = run_report($name, $log, @opts);
	is($ret, 0, "$name: generate report");
	like($report, qr/^Number of queries: 4$/m, "$name: all queries are found");
	like($report, qr/^Total query duration: 1s57(?:\.75)?ms$/m, "$name: total query duration");
	like($report, qr/^Number of events: 2$/m, "$name: errors are found");
	like($report, qr/^Total number of sessions: 1$/m, "$name: session is found");
	like($report, qr/database: bsc, user: postgres.* - select id, name\n\tfrom accounts\n\twhere name = 'bob';/,
		"$name: multi-line query with database and user");
	like($report, qr/ERROR:  duplicate key value violates unique constraint "pg_class_oid_index"\n--\n\t- Date: 2022-12-16 04:00:37\n\t\tDetail: Key \(oid\)=\(16384\) already exists\.\n\t\tStatement: CREATE TABLE t1 \(id int\);/,
		"$name: source location removed, DETAIL and STATEMENT entries attached to the error");
	like($report, qr/ERROR:  relation "transactions" does not exist at character 22\n--\n\t- Date: 2022-12-16 04:00:17\n\t\tStatement: select count\(\*\) from transactions;/,
		"$name: STATEMENT entry attached to the error");
	unlike($report, qr/\[\w+\.c:\d+\]/, "$name: no source location left");
}

# CloudSQL export from Logs Explorer, same layout as the sample attached
# to issue #762: entries indented in the array, host=%h in the prefix,
# temporary files followed by their STATEMENT entry, escaped double quotes.
foreach my $t (['cloudsql_pretty', 't/fixtures/cloudsql_pretty.json', '-p', '%m [%p]: [%l-1] db=%d,user=%u,host=%h '],
		['cloudsql_pretty_noprefix', 't/fixtures/cloudsql_pretty.json'])
{
	my ($name, $log, @opts) = @$t;
	my ($ret, $report) = run_report($name, $log, @opts);
	is($ret, 0, "$name: generate report");
	like($report, qr/^Number temporary files: 3$/m, "$name: temporary files are found");
	like($report, qr/^1\)\s+1,343,488 - 2025-12-03 01:20:03 - database: shop-production, user: app, remote: 10\.0\.0\.70 - SELECT COUNT\(\*\) AS "count_all", "issues"\."kind"/m,
		"$name: temporary file with its STATEMENT entry, database, user and client");
	like($report, qr/^Number of queries: 1$/m, "$name: query is found");
	like($report, qr/ERROR:  column "foo" does not exist at character 8\n--\n\t- Date: 2025-12-03 01:20:05\n\t\tStatement: SELECT foo FROM "items";/,
		"$name: STATEMENT entry attached to the error");
}

done_testing();
