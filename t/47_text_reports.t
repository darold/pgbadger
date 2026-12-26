use Test::More;
use File::Temp qw(tempdir);

# Text reports built from the binary files of the incremental mode, they do not
# know the names of the log files

plan tests => 8;

my $tmp = tempdir('pgbadger_text_XXXX', TMPDIR => 1, CLEANUP => 1);
my $cmd = "perl pgbadger -q --pid-dir $tmp -O $tmp -p '%t [%p] %u\@%d '";

sub slurp
{
	open(my $fh, '<', shift) or return '';
	my $txt = join('', grep { !/^(Generated on|Parsed|Log file:) / } <$fh>);
	close($fh);
	return $txt;
}

open(my $fh, '>', "$tmp/a.log") or die "can't write $tmp/a.log: $!";
print $fh "2026-07-06 10:00:01 UTC [1] u\@d LOG:  duration: 1.500 ms  statement: SELECT 1\n";
print $fh "2026-07-06 10:00:02 UTC [1] u\@d ERROR:  relation \"t1\" does not exist\n";
print $fh "2026-07-06 10:00:02 UTC [1] u\@d STATEMENT:  SELECT * FROM t1\n";
close($fh);

my $day = "$tmp/2026/07/06/out.txt";
foreach my $w ('', '-w')
{
	unlink("$tmp/LAST_PARSED", glob("$tmp/2026/07/06/*"));
	`$cmd -I $w -x txt $tmp/a.log 2>&1`;
	my $txt = slurp($day);

	my $ret = `$cmd -I $w -x txt --rebuild 2>&1`;
	is($?, 0, "--rebuild $w") or diag($ret);
	ok($txt && slurp($day) eq $txt, "same report after --rebuild $w");
}

foreach my $report ('--month-report 2026-07', '--day-report 2026-07-06')
{
	my $ret = `$cmd $report -x txt 2>&1`;
	is($?, 0, $report) or diag($ret);
	like(slurp($report =~ /month/ ? "$tmp/2026/07/out.txt" : $day), qr/SELECT \* FROM t1/, "text report of $report");
}
