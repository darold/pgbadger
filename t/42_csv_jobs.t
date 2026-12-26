use Test::More;
use File::Temp qw(tempdir);

eval { require Text::CSV_XS; 1 }
	or plan skip_all => 'Text::CSV_XS is required for csvlog parsing';

plan tests => 1;

# A csvlog must not be split. When the format was autodetected it was, and
# each process parsed the whole file.

my $tmp = tempdir('pgbadger_csvjobs_XXXX', TMPDIR => 1, CLEANUP => 1);

# Files under 16MB are never split
my $value = 'x' x 900000;
open(my $out, '>', "$tmp/big.csv") or die "can't write $tmp/big.csv: $!";
foreach my $i (10 .. 29)
{
	print $out qq{2026-12-08 10:00:$i.000 UTC,"joe","app",$i,"[local]",6936b2c0.$i,1,"SELECT",2026-12-08 10:00:00 UTC,3/1,0,LOG,00000,"duration: 1.000 ms  statement: SELECT '$value'",,,,,,,,,"psql","client backend",,0\n};
}
close($out);

my ($count) = `perl pgbadger -q -j 2 --pid-dir $tmp -x txt -o - $tmp/big.csv` =~ /^Number of queries: (\d+)$/m;
is($count, 20, 'csvlog parsed once with -j 2');
