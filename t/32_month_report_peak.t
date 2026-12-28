use Test::More;
use File::Temp qw(tempdir);

# Weekly and monthly reports do not keep the counters per second of the days
# already loaded, only the peaks and the lowest and highest second of a minute.
# The result must be the same as with all the counters.

plan tests => 14;

my $tmp = tempdir('pgbadger_month_XXXX', TMPDIR => 1, CLEANUP => 1);
my $pid = 1000;

sub queries
{
	my ($date, $n) = @_;
	return map { $pid++; "$date UTC [$pid] u\@d LOG:  duration: 1.500 ms  statement: SELECT $pid;\n" } (1 .. $n);
}

sub slurp
{
	my $file = shift;
	open(my $fh, '<', $file) or return '';
	local $/;
	return <$fh>;
}

# Log entries that are not in chronological order are in the files of a later
# day. 3 of the 6 queries of the last second of the 7th are logged after the
# first query of the 8th. The peak is in a second of the 6th that has only one
# query in the files of the 6th, the 7 others are in the files of the 9th.
open(my $fh, '>', "$tmp/a.log") or die "can't write $tmp/a.log: $!";
print $fh queries('2026-07-06 10:00:01', 4), queries('2026-07-06 10:00:02', 1), queries('2026-07-06 10:00:03', 2);
print $fh queries('2026-07-07 10:00:01', 5), queries('2026-07-07 23:59:59', 3);
print $fh queries('2026-07-08 00:00:00', 1), queries('2026-07-07 23:59:59', 3);
print $fh queries('2026-07-09 10:00:01', 2), queries('2026-07-06 10:00:02', 7), queries('2026-07-09 10:00:02', 1);
close($fh);

my $out = "$tmp/out";
mkdir $out;
my $cmd = "perl pgbadger -q --pid-dir $tmp -p '%t [%p] %u\@%d '";
my $ret = `$cmd -I -O $out --start-monday $tmp/a.log 2>&1`;
is($?, 0, 'Incremental run over 4 days');
diag($ret) if $?;
$ret = `$cmd --month-report 2026-07 -O $out $out 2>&1`;
is($?, 0, 'Monthly report');
diag($ret) if $?;

my ($week) = glob("$out/2026/week-*/index.html");
foreach my $r (['Weekly', slurp($week // '')], ['Monthly', slurp("$out/2026/07/index.html")])
{
	my ($name, $html) = @$r;
	like($html, qr{>29</span> <span class="figure-label">Number of queries<}, "$name report has all the queries")
		or diag(join("\n", $html =~ /(.*figure-label.*)/g));
	like($html, qr{8 queries/s at 2026-07-06 10:00:02}, "$name report adds up the peak of a second found in the files of the 6th and the 9th");
	like($html, qr{\[\d+, 6\],\[\d+, 1\]}, "$name report adds up the last second of the 7th");
}

SKIP: {
	skip 'JSON::XS is not installed', 4 if (!eval { require JSON::XS; 1 });
	$ret = `$cmd --month-report 2026-07 -x json -O $out $out 2>&1`;
	is($?, 0, 'Monthly report in JSON');
	diag($ret) if $?;
	my $json = eval { JSON::XS::decode_json(slurp("$out/2026/07/out.json")) } || {};
	my ($db) = grep { ref($json->{overall_stat}{$_}) eq 'HASH' && $json->{overall_stat}{$_}{peak} } keys %{$json->{overall_stat}};
	is(scalar keys %{$json->{overall_stat}{$db}{peak}}, 8, 'JSON report has all the seconds');
	is($json->{overall_stat}{$db}{peak}{'2026-07-06 10:00:02'}{query}, 8, 'JSON report has the same peak');
	is(scalar keys %{$json->{per_minute_info}{$db}{20260706}{10}{'00'}{query}{second}}, 3, 'JSON report has all the seconds of a minute');
}

# Windows writes and reads the binary files in text mode. The order of the keys
# is fixed because damaged files are loaded without an error in some orders.
$out = "$tmp/crlf";
mkdir $out;
{
	local ($ENV{PERL_HASH_SEED}, $ENV{PERL_PERTURB_KEYS}) = (0, 0);
	local $ENV{PERLIO} = 'crlf';
	$ret = `$cmd -I -O $out --start-monday $tmp/a.log 2>&1`;
}
is($?, 0, 'Incremental run in text mode');
diag($ret) if $?;
($week) = glob("$out/2026/week-*/index.html");
like(slurp($week // ''), qr{8 queries/s at 2026-07-06 10:00:02}, 'Same peak in the weekly report in text mode');
