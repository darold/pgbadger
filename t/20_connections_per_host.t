use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Time::Local;

# Time series of connections per host in the "Connections per host" report,
# limited to the top hosts (--top-hosts, default 10), the connections of the
# other hosts are summed in the "Others" serie.
# See https://github.com/darold/pgbadger/issues/876

my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: user=%u,db=%d,client=%h ';

# 3 hours of connections from 15 hosts, host 10.0.0.i connects every i+1
# minutes, and a spike of 200 connections from 10.0.0.66 at 10:15
my @lines = ();
my $pid = 1000;
my $base = timegm(0, 0, 9, 4, 11, 2026);
sub ts
{
	my ($t, $ms) = @_;
	my @g = gmtime($t);
	return sprintf("%04d-%02d-%02d %02d:%02d:%02d.%03d UTC", $g[5] + 1900, $g[4] + 1, $g[3], $g[2], $g[1], $g[0], $ms);
}
sub connection
{
	my ($t, $host) = @_;
	$pid++;
	push(@lines, [$t, 0, ts($t, 0) . " [$pid]: user=[unknown],db=[unknown],client=$host LOG:  connection received: host=$host port=5$pid"]);
	push(@lines, [$t, 1, ts($t, 5) . " [$pid]: user=app,db=shop,client=$host LOG:  connection authorized: user=app database=shop application_name=web"]);
	push(@lines, [$t + 2, 2, ts($t + 2, 0) . " [$pid]: user=app,db=shop,client=$host LOG:  disconnection: session time: 0:00:02.000 user=app database=shop host=$host port=5$pid"]);
}
for (my $m = 0; $m < 180; $m++) {
	for my $i (1 .. 15) {
		next if ($m % ($i + 1));
		connection($base + $m * 60 + $i, "10.0.0.$i");
	}
}
for my $n (0 .. 199) {
	connection($base + 75 * 60 + int($n * 1.5), "10.0.0.66");
}
my $log = File::Spec->catfile($dir, 'connections.log');
open(my $o, '>', $log) or die $!;
print $o "$_->[2]\n" foreach (sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @lines);
close($o);

sub run
{
	my ($name, @opts) = @_;
	my $out = File::Spec->catfile($dir, "$name.html");
	my $ret = system($^X, 'pgbadger', '-q', '--no-fork', '--tempdir', $dir,
		'--pid-file', File::Spec->catfile($dir, "$name.pid"), '-o', $out, @opts);
	open(my $fh, '<', $out) or return ($ret, '');
	my $html = do { local $/; <$fh> };
	close($fh);
	return ($ret, $html);
}

# Returns the series of the time series graph: label => [ values ]
sub series
{
	my $html = shift;
	return () if ($html !~ m{id="hostconnections_timeseries_graph"(.*?)charts\.push}s);
	my $js = $1;
	my @labels = $js =~ m{label: "([^"]*)"}g;
	my @data = $js =~ m{_d\d+ = \[(.*?)\];}gs;
	my %series = ();
	for (my $i = 0; $i <= $#labels; $i++) {
		my @values = $data[$i] =~ m{\[\d+, (\d+)\]}g;
		$series{$labels[$i]} = \@values;
	}
	return (\@labels, \%series);
}
sub total { my $t = 0; $t += $_ foreach (@{$_[0]}); return $t; }
sub max { my $m = 0; foreach (@{$_[0]}) { $m = $_ if ($_ > $m); } return $m; }

my ($ret, $html) = run('default', '-p', $PREFIX, $log);
is($ret, 0, 'default: generate report');
my ($labels, $series) = series($html);
is(join(',', @$labels), '10.0.0.66,10.0.0.1,10.0.0.2,10.0.0.3,10.0.0.4,10.0.0.5,10.0.0.6,10.0.0.7,10.0.0.8,10.0.0.9,Others',
	'default: top 10 hosts ordered by number of connections and the others');
is(scalar @{$series->{'10.0.0.66'}}, 36, 'default: one point per 5 minutes period');
is(total($series->{'10.0.0.66'}), 200, 'default: connections of the host');
is(max($series->{'10.0.0.66'}), 200, 'default: the spike is in one period');
is(total($series->{'Others'}), 83, 'default: connections of the other hosts are summed');
my $sum = 0;
$sum += total($series->{$_}) foreach (@$labels);
is($sum, 631, 'default: all connections are reported');

($ret, $html) = run('top3', '-p', $PREFIX, '--top-hosts', '3', $log);
($labels, $series) = series($html);
is(join(',', @$labels), '10.0.0.66,10.0.0.1,10.0.0.2,Others', '--top-hosts 3: top 3 hosts and the others');
is(total($series->{'Others'}), 281, '--top-hosts 3: connections of the other hosts');

($ret, $html) = run('top0', '-p', $PREFIX, '--top-hosts', '0', $log);
unlike($html, qr/hostconnections_timeseries_graph/, '--top-hosts 0: no time series');
like($html, qr/id="connections-per-host"/, '--top-hosts 0: connections per host report is kept');

# Same values when the report is built from binary files
my $bin1 = File::Spec->catfile($dir, 'part1.bin');
my $bin2 = File::Spec->catfile($dir, 'part2.bin');
my ($log1, $log2) = (File::Spec->catfile($dir, 'part1.log'), File::Spec->catfile($dir, 'part2.log'));
open(my $in, '<', $log) or die $!;
open(my $o1, '>', $log1) or die $!;
open(my $o2, '>', $log2) or die $!;
while (my $l = <$in>) {
	if ($l =~ / 1\d:[3-5]\d:/) { print $o2 $l; } else { print $o1 $l; }
}
close($in); close($o1); close($o2);
foreach my $b ([$bin1, $log1], [$bin2, $log2]) {
	is(system($^X, 'pgbadger', '-q', '--no-fork', '--tempdir', $dir, '--pid-file', File::Spec->catfile($dir, 'bin.pid'),
		'-p', $PREFIX, '-o', $b->[0], $b->[1]), 0, "build binary file $b->[0]");
}
($ret, $html) = run('frombin', $bin1, $bin2);
my ($blabels, $bseries) = series($html);
($labels, $series) = series((run('default2', '-p', $PREFIX, $log))[1]);
is(join(',', @$blabels), join(',', @$labels), 'binary files: same hosts');
is(join(',', map { join(' ', @{$bseries->{$_}}) } @$blabels), join(',', map { join(' ', @{$series->{$_}}) } @$labels),
	'binary files: same connections per period');

done_testing();
