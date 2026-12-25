use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);

# Weeks of the incremental reports, see get_week_id():
#   - a week has always 7 days, a week over two years is stored into the
#     directory of one year only (ISO year with --iso-week-number) and its
#     report has the days of both years;
#   - the weeks of two years never share a directory: with ISO week numbers
#     the week of 2024-12-31 was stored into 2024/week-01 like the week of
#     2024-01-02;
#   - the number of a week is never more than 53: when the 1st of January is
#     the first day of a week, 2024 with --start-monday or 2023 by default,
#     all the weeks were numbered from 02 up to 54;
#   - weeks with the same number in two years are all built in the same run.

my $pgbadger = File::Spec->rel2abs('pgbadger');
my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

sub slurp
{
	open(my $fh, '<', shift) or return '';
	my $s = do { local $/; <$fh> };
	close($fh);
	return $s;
}

# Write a log with $n queries per day and build the incremental reports
sub build
{
	my ($name, $days, @args) = @_;

	my $log = "$dir/$name.log";
	open(my $o, '>', $log) or die $!;
	foreach my $d (sort @$days)
	{
		my ($day, $n) = split(/:/, $d);
		$n ||= 1;
		for (my $i = 0; $i < $n; $i++) {
			printf $o "%s 10:00:%02d.000 UTC [100]: [1-1] user=app,db=shop,app=psql,client=10.0.0.5 LOG:  duration: 1.000 ms  statement: SELECT %d\n", $day, $i, $i;
		}
	}
	close($o);
	my $out = "$dir/$name";
	mkdir($out);
	my $ret = system($^X, $pgbadger, '-q', '-I', '-O', $out, '--pid-dir', $dir, '--prefix', $PREFIX, @args, $log);
	return ($ret, $out);
}

# Weekly reports found in the output directory
sub weeks
{
	my $out = shift;
	return join(' ', map { s#^\Q$out\E/##r } sort glob("$out/*/week-*"));
}

# Number of queries of a report
sub nqueries
{
	my $html = slurp(shift);
	return ($html =~ m{<span class="figure">([\d,]+)</span> <span class="figure-label">Number of queries</span>}) ? $1 : 0;
}

# ISO weeks
my ($ret, $out) = build('iso', ['2024-01-02:2', '2024-12-30:3', '2025-01-02:4', '2021-01-02:5', '2021-01-04:6'], '--iso-week-number');
is($ret, 0, 'ISO weeks: incremental reports');
is(weeks($out), '2020/week-53 2021/week-01 2024/week-01 2025/week-01', 'ISO weeks: one directory per week, in the directory of the ISO year');
is(nqueries("$out/2024/week-01/index.html"), 2, 'ISO weeks: week 01 of 2024 only has its own day');
is(nqueries("$out/2025/week-01/index.html"), 7, 'ISO weeks: week 01 of 2025 has the days of 2024 and 2025');
is(nqueries("$out/2020/week-53/index.html"), 5, 'ISO weeks: 2021-01-02 is in week 53 of 2020');
like(slurp("$out/index.html"), qr{href="2025/week-01/index.html"[^<]*>01<}, 'ISO weeks: the calendar of December links to week 01 of the next year');

# Weeks starting on Monday, 2024-01-01 is a Monday
($ret, $out) = build('monday', ['2024-01-01:2', '2024-12-29:3', '2024-12-30:4', '2025-01-05:5'], '--start-monday');
is($ret, 0, 'Weeks starting on Monday: incremental reports');
is(weeks($out), '2024/week-01 2024/week-52 2025/week-01', 'Weeks starting on Monday: no week 54');
is(nqueries("$out/2025/week-01/index.html"), 9, 'Weeks starting on Monday: week 01 of 2025 starts on 2024-12-30');

# Weeks starting on Sunday, 2023-01-01 and 2017-01-01 are Sundays
($ret, $out) = build('sunday', ['2023-01-01:2', '2023-12-30:3', '2023-12-31:4', '2017-09-06:5']);
is($ret, 0, 'Weeks starting on Sunday: incremental reports');
is(weeks($out), '2017/week-36 2023/week-01 2023/week-52 2024/week-01', 'Weeks starting on Sunday: no week 54, 2017-09-06 in week 36');
is(nqueries("$out/2024/week-01/index.html"), 4, 'Weeks starting on Sunday: week 01 of 2024 starts on 2023-12-31');

# Weeks with the same number in two years
($ret, $out) = build('years', ['2024-03-05:2', '2025-03-04:3']);
is($ret, 0, 'Same week number in two years: incremental reports');
is(weeks($out), '2024/week-10 2025/week-10', 'Same week number in two years: both weekly reports built');
is(nqueries("$out/2024/week-10/index.html") . ' ' . nqueries("$out/2025/week-10/index.html"), '2 3', 'Same week number in two years: each report has its own days');

done_testing();
