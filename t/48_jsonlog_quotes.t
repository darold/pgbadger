use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

# An escaped quote followed by a brace is part of the query.
my $dir = tempdir(CLEANUP => 1);
open(my $log, '>', "$dir/queries.log") or die $!;
print $log <<'LOG';
{"timestamp":"2026-01-01 10:00:00 UTC","pid":101,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT '{\"a\":\"b\"}'::json","backend_type":"client backend"}
{"timestamp":"2026-01-01 10:00:01 UTC","pid":101,"error_severity":"LOG","message":"duration: 2.000 ms  statement: SELECT '{\"a\":\"b\"}'::jsonb"}
{"timestamp":"2026-01-01 10:00:02 UTC","pid":101,"error_severity":"ERROR","message":"relation \"t\" does not exist","statement":"INSERT INTO t VALUES ('{\"a\":\"b\"}')"}
{"logging_pod":"pod","record":{"log_time":"2026-01-01 10:00:03 UTC","process_id":"102","error_severity":"LOG","message":"duration: 3.000 ms  statement: SELECT '{\"cn\":\"pg\"}'::json"}}
{"record_log_time_s":"2026-01-01 10:00:04 UTC","record_process_id_s":"103","record_application_name_s":"psql","record_error_severity_s":"LOG","record_query_s":"duration: 4.000 ms  statement: SELECT '{\"db\":\"azure\"}'::jsonb"}
LOG
close($log);

my $ret = system($^X, 'pgbadger', '-q', '-f', 'jsonlog', '--pid-dir', $dir,
	'-o', "$dir/out.txt", "$dir/queries.log");
is($ret, 0, 'generate text report');
open(my $fh, '<', "$dir/out.txt") or die $!;
my $report = do { local $/; <$fh> };
close($fh);

like($report, qr/SELECT '\{"a":"b"\}'::json;/, 'complete query before another field');
like($report, qr/SELECT '\{"a":"b"\}'::jsonb;/, 'complete query in the last field');
like($report, qr/Statement: INSERT INTO t VALUES \('\{"a":"b"\}'\)/, 'statement of an error');
like($report, qr/SELECT '\{"cn":"pg"\}'::json;/, 'CloudNativePG message');
like($report, qr/SELECT '\{"db":"azure"\}'::jsonb;/, 'Azure query');
like($report, qr/^Number of unique normalized queries: 2$/m, 'the two casts are counted separately');

done_testing();
