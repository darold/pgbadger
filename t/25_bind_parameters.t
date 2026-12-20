use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

# Without parameters, or with less parameters than placeholders, all $N of a
# query were replaced by an empty string, string constants included.

my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

my $log = File::Spec->catfile($dir, 'bind.log');
open(my $o, '>', $log) or die $!;
print $o <<'EOF';
2025-01-01 10:00:00.300 UTC [100]: [1-1] user=app,db=shop,app=jdbc,client=10.0.0.1 LOG:  duration: 3.500 ms  execute S_1: SELECT * FROM items WHERE id = $1 AND kind = $2
2025-01-01 10:00:01.000 UTC [101]: [1-1] user=app,db=shop,app=psql,client=10.0.0.2 LOG:  duration: 2.500 ms  statement: SELECT '$5.00' AS price FROM items
2025-01-01 10:00:02.000 UTC [102]: [1-1] user=app,db=shop,app=jdbc,client=10.0.0.3 LOG:  duration: 1.500 ms  execute S_2: SELECT * FROM items WHERE id = $1 AND kind = $2 AND n > $3
2025-01-01 10:00:02.000 UTC [102]: [2-1] user=app,db=shop,app=jdbc,client=10.0.0.3 DETAIL:  parameters: $1 = '7', $2 = 'x'
EOF
close($o);

my $out = File::Spec->catfile($dir, 'out.txt');
my $ret = system($^X, 'pgbadger', '-q', '--tempdir', $dir, '--pid-file', File::Spec->catfile($dir, 'pid1'),
	'--prefix', $PREFIX, '-o', $out, $log);
is($ret, 0, 'text report');
open(my $fh, '<', $out) or die $!;
my $txt = do { local $/; <$fh> };
close($fh);
like($txt, qr/^1\) 3\.5ms .* - SELECT \* FROM items WHERE id = \$1 AND kind = \$2;$/m, 'placeholders kept without parameters');
like($txt, qr/^2\) 2\.5ms .* - SELECT '\$5\.00' AS price FROM items;$/m, 'string constant kept');
like($txt, qr/^3\) 1\.5ms .* - SELECT \* FROM items WHERE id = '7' AND kind = 'x' AND n > \$3;$/m, 'parameters applied, missing one kept');

my $dump = File::Spec->catfile($dir, 'dump.txt');
$ret = system($^X, 'pgbadger', '-q', '--tempdir', $dir, '--pid-file', File::Spec->catfile($dir, 'pid2'),
	'--prefix', $PREFIX, '--dump-all-queries', '-o', $dump, $log);
is($ret, 0, 'dump all queries');
open($fh, '<', $dump) or die $!;
my @q = <$fh>;
close($fh);
chomp(@q);
is_deeply(\@q, [
	q{SELECT * FROM items WHERE id = $1 AND kind = $2;},
	q{SELECT '$5.00' AS price FROM items;},
	q{SELECT * FROM items WHERE id = '7' AND kind = 'x' AND n > $3;},
], 'dumped queries');

done_testing();
