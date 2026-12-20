use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use JSON::XS;

# Some LOG messages are counted as errors (stored with the ERROR level) and
# their level is restored in the reports. In the JSON output the level was
# restored with patterns applied to the whole JSON text: a pattern starting
# with .* could change the level of another error message, following the
# order of the keys in the JSON text, and only the first message of each
# kind was changed.

my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%t [%p]: [%l-1] user=%u,db=%d ';

my $log = File::Spec->catfile($dir, 'level.log');
open(my $o, '>', $log) or die $!;
print $o <<'EOF_LOG';
2025-01-01 00:00:00 UTC [101]: [1-1] user=u1,db=db1 ERROR:  duplicate key value violates unique constraint "items_pkey"
2025-01-01 00:00:01 UTC [102]: [1-1] user=u1,db=db1 LOG:  process 102 still waiting for ShareLock on transaction 7932601 after 1000.600 ms
2025-01-01 00:00:02 UTC [103]: [1-1] user=u1,db=db1 ERROR:  relation "foo" does not exist at character 15
2025-01-01 00:00:03 UTC [104]: [1-1] user=u1,db=db1 LOG:  process 104 still waiting for ShareLock on transaction 7932602 after 1000.100 ms
2025-01-01 00:00:04 UTC [105]: [1-1] user=u1,db=db1 ERROR:  syntax error at or near "selec" at character 1
2025-01-01 00:00:05 UTC [100]: [1-1] user=,db= LOG:  parameter "work_mem" changed to "64MB"
2025-01-01 00:00:06 UTC [106]: [1-1] user=u1,db=db1 ERROR:  duplicate key value violates unique constraint "items_pkey"
EOF_LOG
close($o);

my $nok = 0;
foreach my $seed (1 .. 8)
{
	local $ENV{PERL_HASH_SEED} = $seed;
	my $out = File::Spec->catfile($dir, "out$seed.json");
	my $ret = system($^X, 'pgbadger', '-q', '--tempdir', $dir, '--pid-file', File::Spec->catfile($dir, "pid$seed"),
		'--prefix', $PREFIX, '-o', $out, $log);
	$nok++ if ($ret != 0);
	open(my $fh, '<', $out) or die $!;
	my $json = do { local $/; <$fh> };
	close($fh);
	my $data = decode_json($json);
	my @keys = keys %{$data->{error_info}{postgres}};
	my $levels = join(', ', map { /^(\w+):  (\S+ \S+)/ ? "$1 $2" : $_ } sort @keys);
	is($levels, 'ERROR duplicate key, ERROR relation "...", ERROR syntax error, LOG parameter "...", LOG process ...',
		"error levels in JSON output with hash seed $seed");
	unlike($json, qr/ERROR:  process \d+ still waiting/, "all samples of a LOG message have the LOG level with hash seed $seed");
}
is($nok, 0, 'JSON reports');

done_testing();
