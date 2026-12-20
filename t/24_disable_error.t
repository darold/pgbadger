use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

# With --disable-error the DETAIL and STATEMENT lines were all ignored, also
# when they belong to a LOG message: the parameters of prepared queries were
# not applied and the queries of temporary files were lost.

my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

my $log = File::Spec->catfile($dir, 'disable_error.log');
open(my $o, '>', $log) or die $!;
print $o <<'EOF';
2025-01-01 10:00:00.300 UTC [100]: [1-1] user=app,db=shop,app=jdbc,client=10.0.0.1 LOG:  duration: 1.500 ms  execute S_1: SELECT * FROM items WHERE id = $1
2025-01-01 10:00:00.300 UTC [100]: [2-1] user=app,db=shop,app=jdbc,client=10.0.0.1 DETAIL:  parameters: $1 = '42'
2025-01-01 10:00:01.000 UTC [102]: [1-1] user=app,db=shop,app=psql,client=10.0.0.3 LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmp102.0", size 104857600
2025-01-01 10:00:01.000 UTC [102]: [2-1] user=app,db=shop,app=psql,client=10.0.0.3 STATEMENT:  SELECT * FROM big ORDER BY x
2025-01-01 10:00:02.000 UTC [103]: [1-1] user=app,db=shop,app=psql,client=10.0.0.4 ERROR:  relation "nope" does not exist
2025-01-01 10:00:02.000 UTC [103]: [2-1] user=app,db=shop,app=psql,client=10.0.0.4 STATEMENT:  SELECT * FROM nope
2025-01-01 10:00:03.000 UTC [101]: [1-1] user=app,db=shop,app=psql,client=10.0.0.2 LOG:  duration: 0.500 ms  statement: UPDATE items SET n = n + 1 WHERE id = 4
EOF
close($o);

foreach my $opt ('', '--disable-error')
{
	my $out = File::Spec->catfile($dir, "out$opt.txt");
	my @args = ('-q', '--tempdir', $dir, '--pid-file', File::Spec->catfile($dir, "pid$opt"),
		'--prefix', $PREFIX, '-o', $out);
	push(@args, $opt) if ($opt);
	my $ret = system($^X, 'pgbadger', @args, $log);
	is($ret, 0, "text report $opt");
	open(my $fh, '<', $out) or die $!;
	my $txt = do { local $/; <$fh> };
	close($fh);
	my $label = $opt || 'default';
	like($txt, qr/^1\) 1\.5ms .*bind query: yes - SELECT \* FROM items WHERE id = '42';$/m, "$label: parameters applied");
	like($txt, qr/- Queries generating the largest temporary files -+\n\nRank\s+Size\s+Query\n1\)\s+104,857,600 - .* - SELECT \* FROM big ORDER BY x;/,
		"$label: query of the temporary file");
	if ($opt) {
		unlike($txt, qr/nope/, "$label: error not reported");
	}
}

done_testing();
