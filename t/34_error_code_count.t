use Test::More tests => 4;
use File::Temp qw(tempdir);

# The error class distribution must count all the errors, not only the ones
# kept as samples, when statistics are loaded from binary data.

my $tmp = tempdir('pgbadger_errcode_XXXX', TMPDIR => 1, CLEANUP => 1);
my $cmd = "perl pgbadger -q --pid-dir $tmp -p '%t [%p]: user=%u,db=%d,sqlstate=%e ' -x txt";

foreach my $f (1, 2)
{
	open(my $out, '>', "$tmp/$f.log") or die "can't write $tmp/$f.log: $!";
	foreach my $m (10 .. 29)
	{
		my $prefix = "2026-12-08 1$f:$m:00 UTC [10]: user=joe,db=app,sqlstate=42P01";
		print $out "$prefix ERROR:  relation \"t\" does not exist at character 15\n";
		print $out "$prefix STATEMENT:  SELECT * FROM t\n";
	}
	close($out);
}

like(`$cmd --no-fork -o - $tmp/1.log`, qr/42P01\t\t20\t/, 'Errors per code without fork');
like(`$cmd -o - $tmp/1.log`, qr/42P01\t\t20\t/, 'Errors per code');
like(`$cmd -J 2 -o - $tmp/1.log $tmp/2.log`, qr/42P01\t\t40\t/, 'Errors per code in several files');
`perl pgbadger -q --pid-dir $tmp -p '%t [%p]: user=%u,db=%d,sqlstate=%e ' -o $tmp/$_.bin $tmp/$_.log` foreach (1, 2);
like(`$cmd -o - $tmp/1.bin $tmp/2.bin`, qr/42P01\t\t40\t/, 'Errors per code from binary files');
