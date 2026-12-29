use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use JSON::XS;

# With --anonymize no digit of a number must be left, however it is written.
my $dir = tempdir(CLEANUP => 1);
my @numbers = ('77', '77e2', '77E-2', '7.e7', '7_7', '0x7a7', '0b111', '0o77', '77.7', '.77', '7.7e77', '7_7.7_7');

open(my $fh, '>', "$dir/in.log") or die $!;
my $sec = 10;
foreach my $sql ((map { ("price-$_", "price - $_") } @numbers), 'tab7_7, "a77-7e7-7_7", $7', "t\xc3\xa97_7") {
	print $fh "2026-12-28 10:00:" . $sec++ . " UTC [100]: user=u,db=d LOG:  duration: 10.000 ms  statement: SELECT $sql FROM goods\n";
}
close($fh);

sub report
{
	my ($out, @opt) = @_;
	is(system($^X, 'pgbadger', '-q', '--pid-dir', $dir, '-f', 'stderr', '-p', '%t [%p]: user=%u,db=%d ', '-o', "$dir/$out", @opt, "$dir/in.log"), 0, $out);
	open(my $in, '<', "$dir/$out") or return '';
	local $/;
	return <$in>;
}

my $json = decode_json(&report('out.json', '--anonymize'));
my %queries = %{$json->{normalyzed_info}{postgres}};
my %count = map { $_ => $queries{$_}{count} } grep { !/[^\x00-\x7f]/ } keys %queries;
is_deeply(\%count, {
	'select price-? from goods;' => 8, 'select price - ? from goods;' => 8,
	'select price-?.? from goods;' => 3, 'select price - ?.? from goods;' => 3,
	'select price-.? from goods;' => 1, 'select price - .? from goods;' => 1,
	'select tab7_7, "a77-7e7-7_7", ? from goods;' => 1,
}, 'one normalized query for all numbers');

my @samples = map { $_->{query} } map { values %{$_->{samples}} } values %queries;
is(scalar(grep { /price ?- ?/ && !/price ?- ?(?:\d{4})?(?:\.?\d{4})? FROM/ } @samples), 0, 'numbers of the examples are replaced');
is(scalar(grep { /tab7_7, "a\d*7-7e7-7_7", \$7/ } @samples), 1, 'names and parameters are not');

my $dump = &report('dump.txt', '--anonymize', '--dump-all-queries');
unlike($dump, qr/price ?- ?\S*(?:[ex_]|0[bo])/i, 'dump of the queries');
like($dump, qr/SELECT t\xc3\xa97_7 FROM/, 'digits of a non-ASCII name are kept');
like(&report('plain.json'), qr/price-7_7\.7_7/, 'nothing is replaced without --anonymize');

done_testing();
