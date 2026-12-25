use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use JSON::XS;

# With several -o options all the reports must be the same than when they are
# built alone: building a report changes the statistics in memory, a JSON
# report built after an HTML report missed data (largest temporary files,
# connections per minute, ...).

my $pgbadger = File::Spec->rel2abs('pgbadger');

# Entries with the same value are listed in the order of the keys of a hash,
# use the same order in all runs
$ENV{PERL_HASH_SEED} = 0;
$ENV{PERL_PERTURB_KEYS} = 0;
my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

my $log = File::Spec->catfile($dir, 'multi.log');
open(my $o, '>', $log) or die $!;
print $o <<'EOF_LOG';
2025-01-01 00:00:01.000 UTC [100]: [1-1] user=[unknown],db=[unknown],app=[unknown],client=10.0.0.5 LOG:  connection received: host=10.0.0.5 port=50000
2025-01-01 00:00:01.100 UTC [100]: [2-1] user=app,db=shop,app=[unknown],client=10.0.0.5 LOG:  connection authorized: user=app database=shop
2025-01-01 00:00:02.000 UTC [100]: [3-1] user=app,db=shop,app=psql,client=10.0.0.5 LOG:  duration: 12.500 ms  statement: SELECT * FROM items WHERE id = 1
2025-01-01 00:00:03.000 UTC [100]: [4-1] user=app,db=shop,app=psql,client=10.0.0.5 LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmp100.0", size 1073741824
2025-01-01 00:00:03.000 UTC [100]: [5-1] user=app,db=shop,app=psql,client=10.0.0.5 STATEMENT:  SELECT * FROM huge ORDER BY x
2025-01-01 00:00:04.000 UTC [100]: [6-1] user=app,db=shop,app=psql,client=10.0.0.5 LOG:  duration: 2500.000 ms  statement: SELECT * FROM huge ORDER BY x
2025-01-01 00:00:05.000 UTC [100]: [7-1] user=app,db=shop,app=psql,client=10.0.0.5 ERROR:  duplicate key value violates unique constraint "items_pkey"
2025-01-01 00:00:05.000 UTC [100]: [8-1] user=app,db=shop,app=psql,client=10.0.0.5 STATEMENT:  INSERT INTO items VALUES (1)
2025-01-01 00:00:06.000 UTC [100]: [9-1] user=app,db=shop,app=psql,client=10.0.0.5 LOG:  disconnection: session time: 0:00:05.000 user=app database=shop host=10.0.0.5 port=50000
2025-01-01 00:01:01.000 UTC [101]: [1-1] user=[unknown],db=[unknown],app=[unknown],client=10.0.0.6 LOG:  connection received: host=10.0.0.6 port=50001
2025-01-01 00:01:01.100 UTC [101]: [2-1] user=app,db=shop,app=[unknown],client=10.0.0.6 LOG:  connection authorized: user=app database=shop
2025-01-01 00:01:02.000 UTC [101]: [3-1] user=app,db=shop,app=psql,client=10.0.0.6 LOG:  process 101 still waiting for ShareLock on transaction 1234 after 1000.100 ms
2025-01-01 00:01:03.000 UTC [101]: [4-1] user=app,db=shop,app=psql,client=10.0.0.6 LOG:  process 101 acquired ShareLock on transaction 1234 after 2000.200 ms
2025-01-01 00:01:03.000 UTC [101]: [5-1] user=app,db=shop,app=psql,client=10.0.0.6 STATEMENT:  UPDATE items SET v = 1 WHERE id = 1
2025-01-01 00:01:04.000 UTC [101]: [6-1] user=app,db=shop,app=psql,client=10.0.0.6 LOG:  duration: 2100.000 ms  statement: UPDATE items SET v = 1 WHERE id = 1
2025-01-01 00:01:05.000 UTC [101]: [7-1] user=app,db=shop,app=psql,client=10.0.0.6 LOG:  disconnection: session time: 0:00:04.000 user=app database=shop host=10.0.0.6 port=50001
EOF_LOG
close($o);

sub run
{
	my ($name, @args) = @_;

	mkdir("$dir/$name");
	my $ret = system($^X, $pgbadger, '-q', '--tempdir', $dir, '--pid-dir', $dir, '--prefix', $PREFIX, @args, $log);
	return $ret;
}

sub slurp
{
	open(my $fh, '<', shift) or return '';
	my $s = do { local $/; <$fh> };
	close($fh);
	$s =~ s/^Generated on .*$//mg;
	$s =~ s/^Parsed .*$//mg;
	return $s;
}

# Reports built alone
foreach my $ext ('json', 'txt') {
	is(run("alone_$ext", '-o', "$dir/alone_$ext/out.$ext"), 0, "$ext report alone");
}

# Reports built together, in several orders
foreach my $order (['html', 'txt', 'json'], ['txt', 'html', 'json'], ['json', 'txt', 'html'])
{
	my $name = join('_', @$order);
	is(run($name, map { ('-o', "$dir/$name/out.$_") } @$order), 0, "reports $name");
	my $alone = decode_json(slurp("$dir/alone_json/out.json"));
	my $multi = decode_json(slurp("$dir/$name/out.json"));
	is_deeply($multi, $alone, "JSON report built with $name is the same than alone");
	is(slurp("$dir/$name/out.txt"), slurp("$dir/alone_txt/out.txt"), "text report built with $name is the same than alone");
}

# --explode with several databases, the reports of each database are built
# by child processes with -j 2
open(my $in, '<', $log) or die $!;
my $log2 = "$dir/multi2.log";
open(my $out, '>', $log2) or die $!;
while (my $l = <$in>) {
	$l =~ s/db=shop/db=crm/ if ($l =~ /\[101\]/);
	$l =~ s/database=shop/database=crm/ if ($l =~ /\[101\]/);
	print $out $l;
}
close($in);
close($out);
foreach my $name ('alone_db', 'multi_db') {
	mkdir("$dir/$name");
}
foreach my $ext ('json', 'txt') {
	system($^X, $pgbadger, '-q', '-E', '--tempdir', $dir, '--pid-dir', $dir, '--prefix', $PREFIX, '-o', "$dir/alone_db/out.$ext", $log2);
}
is(system($^X, $pgbadger, '-q', '-E', '-j', '2', '--tempdir', $dir, '--pid-dir', $dir, '--prefix', $PREFIX,
	'-o', "$dir/multi_db/out.html", '-o', "$dir/multi_db/out.txt", '-o', "$dir/multi_db/out.json", $log2), 0, 'explode with several databases and outputs');
foreach my $db ('shop', 'crm')
{
	ok(-s "$dir/alone_db/${db}_out.json" && -s "$dir/multi_db/${db}_out.json", "JSON reports of database $db");
	is_deeply(decode_json(slurp("$dir/multi_db/${db}_out.json")), decode_json(slurp("$dir/alone_db/${db}_out.json") || '{}'),
		"JSON report of database $db is the same than alone");
	is(slurp("$dir/multi_db/${db}_out.txt"), slurp("$dir/alone_db/${db}_out.txt"), "text report of database $db is the same than alone");
}
my @left = glob("$dir/pgbadger_tmp_*.bin");
is(scalar @left, 0, 'temporary binary file removed');

done_testing();
