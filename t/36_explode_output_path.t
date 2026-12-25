use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);

# With --explode the database name was added in front of the path of the
# output file: -o rep/out.html gave shop_rep/out.html (or rep//shop_rep/out.html)
# and pgbadger failed to write the report.

my $pgbadger = File::Spec->rel2abs('pgbadger');
my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

my $log = File::Spec->catfile($dir, 'explode.log');
open(my $o, '>', $log) or die $!;
print $o <<'EOF_LOG';
2025-01-01 00:00:02.000 UTC [100]: [1-1] user=app,db=shop,app=psql,client=10.0.0.5 LOG:  duration: 12.500 ms  statement: SELECT * FROM items WHERE id = 1
2025-01-01 00:00:04.000 UTC [101]: [1-1] user=app,db=crm,app=psql,client=10.0.0.6 LOG:  duration: 2500.000 ms  statement: SELECT * FROM huge ORDER BY x
EOF_LOG
close($o);

sub run
{
	my ($name, @args) = @_;

	mkdir("$dir/$name");
	return system($^X, $pgbadger, '-q', '-E', '--tempdir', $dir, '--pid-dir', $dir, '--prefix', $PREFIX, @args, $log);
}

is(run('rep1', '-o', "$dir/rep1/out.html"), 0, 'explode with a path in the output file');
ok(-s "$dir/rep1/shop_out.html" && -s "$dir/rep1/crm_out.html", 'reports written in the directory of the output file');

is(run('rep2', '-o', "$dir/rep2/out.html", '-o', "$dir/rep2/out.txt"), 0, 'explode with a path and several output files');
ok(-s "$dir/rep2/shop_out.html" && -s "$dir/rep2/shop_out.txt" && -s "$dir/rep2/crm_out.txt", 'reports written in the directory of the output files');

is(run('rep3', '-O', "$dir/rep3", '-o', 'out.txt'), 0, 'explode with an output directory');
ok(-s "$dir/rep3/shop_out.txt" && -s "$dir/rep3/crm_out.txt", 'reports written in the output directory');

mkdir("$dir/rep4");
my $ret = system("cd $dir/rep4 && $^X $pgbadger -q -E --tempdir $dir --pid-dir $dir --prefix '$PREFIX' -o out.txt $log");
is($ret, 0, 'explode without path');
ok(-s "$dir/rep4/shop_out.txt" && -s "$dir/rep4/crm_out.txt", 'reports written in the current directory');

done_testing();
