use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

# The lists of the queries that waited the most, of the largest temporary
# files and of the queries generating the most cancellation were sorted on
# the date compared as a number instead of the wait time, size or count:
# with a log spanning two years the entries of the last year came first.

my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

my $log = File::Spec->catfile($dir, 'year.log');
open(my $o, '>', $log) or die $!;
print $o <<'EOF_LOG';
2025-12-31 23:59:50.000 UTC [200]: [1-1] user=app,db=shop,app=psql,client=10.0.0.5 LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmp200.0", size 1073741824
2025-12-31 23:59:50.000 UTC [200]: [2-1] user=app,db=shop,app=psql,client=10.0.0.5 STATEMENT:  SELECT * FROM huge ORDER BY x
2025-12-31 23:59:55.000 UTC [300]: [1-1] user=app,db=shop,app=psql,client=10.0.0.6 LOG:  process 300 acquired ShareLock on transaction 1001 after 9000.000 ms
2025-12-31 23:59:55.000 UTC [300]: [2-1] user=app,db=shop,app=psql,client=10.0.0.6 STATEMENT:  UPDATE long_wait SET v = 1
2025-12-31 23:59:58.000 UTC [400]: [1-1] user=app,db=shop,app=psql,client=10.0.0.7 ERROR:  canceling statement due to statement timeout
2025-12-31 23:59:58.000 UTC [400]: [2-1] user=app,db=shop,app=psql,client=10.0.0.7 STATEMENT:  SELECT pg_sleep(100)
2025-12-31 23:59:59.000 UTC [401]: [1-1] user=app,db=shop,app=psql,client=10.0.0.7 ERROR:  canceling statement due to statement timeout
2025-12-31 23:59:59.000 UTC [401]: [2-1] user=app,db=shop,app=psql,client=10.0.0.7 STATEMENT:  SELECT pg_sleep(100)
2026-01-01 00:00:05.000 UTC [201]: [1-1] user=app,db=shop,app=psql,client=10.0.0.5 LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmp201.0", size 1048576
2026-01-01 00:00:05.000 UTC [201]: [2-1] user=app,db=shop,app=psql,client=10.0.0.5 STATEMENT:  SELECT * FROM small ORDER BY x
2026-01-01 00:00:06.000 UTC [301]: [1-1] user=app,db=shop,app=psql,client=10.0.0.6 LOG:  process 301 acquired ShareLock on transaction 1002 after 1500.000 ms
2026-01-01 00:00:06.000 UTC [301]: [2-1] user=app,db=shop,app=psql,client=10.0.0.6 STATEMENT:  UPDATE short_wait SET v = 1
2026-01-01 00:00:07.000 UTC [402]: [1-1] user=app,db=shop,app=psql,client=10.0.0.7 ERROR:  canceling statement due to statement timeout
2026-01-01 00:00:07.000 UTC [402]: [2-1] user=app,db=shop,app=psql,client=10.0.0.7 STATEMENT:  SELECT pg_sleep(5)
2026-01-01 00:00:10.000 UTC [101]: [1-1] user=app,db=shop,app=psql,client=10.0.0.2 LOG:  duration: 0.500 ms  statement: SELECT 1
EOF_LOG
close($o);

foreach my $ext ('txt', 'html')
{
	my $out = File::Spec->catfile($dir, "out.$ext");
	my $ret = system($^X, 'pgbadger', '-q', '--tempdir', $dir, '--pid-file', File::Spec->catfile($dir, "pid.$ext"),
		'--prefix', $PREFIX, '-o', $out, $log);
	is($ret, 0, "$ext report");
	open(my $fh, '<', $out) or die $!;
	my $rep = do { local $/; <$fh> };
	close($fh);
	if ($ext eq 'txt')
	{
		like($rep, qr/- Queries that waited the mosts -+\n\nRank\s+Wait time \(s\)\s+Query\n1\)\s+9s .* - UPDATE long_wait SET v = 1;\n--\n2\)\s+1s500ms .* - UPDATE short_wait SET v = 1;/,
			'txt: queries that waited the most sorted on the wait time');
		like($rep, qr/- Queries generating the largest temporary files -+\n\nRank\s+Size\s+Query\n1\)\s+1,073,741,824 - .* - SELECT \* FROM huge ORDER BY x;/,
			'txt: largest temporary files sorted on the size');
	}
	else
	{
		my ($html) = $rep =~ /id="queries-that-waited-most"(.*?)<\/table>/s;
		$html //= '';
		like($html, qr/long_wait.*short_wait/s, 'html: queries that waited the most sorted on the wait time');
	}
}

done_testing();
