use Test::More tests => 25;
use File::Temp qw(tempdir);
use Storable qw(fd_retrieve);

# In incremental mode the binary files of the finished days are merged into a
# single file, reports must not change and data must never be lost or counted
# twice, even if the merge has been interrupted.

# The order of equal entries in the reports must not change
$ENV{PERL_HASH_SEED} = 0;
$ENV{PERL_PERTURB_KEYS} = 0;

my $tmp = tempdir('pgbadger_days_XXXX', TMPDIR => 1, CLEANUP => 1);
my $cmd = "perl pgbadger -q --pid-dir $tmp -p '%t [%p]: user=%u,db=%d,client=%h,sqlstate=%e '";

# Two files per day with 10 and 20 queries, one error and one temporary file
foreach my $day ('08', '09', '10')
{
	foreach my $f (1, 2)
	{
		open(my $out, '>', "$tmp/$day-$f.log") or die "can't write $tmp/$day-$f.log: $!";
		foreach my $i (1 .. $f * 10)
		{
			my $prefix = sprintf("2026-12-$day 1$f:%02d:00 UTC [%d]: user=u$f,db=app,client=10.0.0.$f,sqlstate=", $i, 100 + $i);
			# All durations are different
			printf $out "%s00000 LOG:  duration: %d.%d%d0 ms  statement: SELECT * FROM t%d WHERE id = %d\n", $prefix, $i, $f, $day, $i % 4, $i;
			next if ($i > $f);
			print $out "${prefix}42P01 ERROR:  relation \"x$f\" does not exist at character 15\n";
			print $out "${prefix}42P01 STATEMENT:  SELECT * FROM x$f\n";
			print $out "${prefix}00000 LOG:  temporary file: path \"base/pgsql_tmp/pgsql_tmp1.0\", size ${f}000000\n";
			print $out "${prefix}00000 STATEMENT:  SELECT * FROM big$f ORDER BY 1\n";
		}
		close($out);
	}
}

sub files { my ($dir, $day) = @_; return map { s#.*/##r } glob("$dir/2026/12/$day/*.bin"); }

sub leftover { my $dir = shift; return scalar(() = glob("$dir/2026/12/*/.merge*")); }

sub queries
{
	my $n = 0;
	foreach my $f (@_)
	{
		open(my $in, '<', $f) or die "can't read $f: $!";
		$n += fd_retrieve($in)->{overall_stat}{postgres}{queries_number};
		close($in);
	}
	return $n;
}

# Content of the reports without what depends of the execution
sub reports
{
	my $dir = shift;
	my %html = ();
	foreach my $r ('12/08', '12/09', '12/10', 'week-50')
	{
		open(my $in, '<', "$dir/2026/$r/index.html") or next;
		local $/ = undef;
		$html{$r} = <$in>;
		close($in);
		$html{$r} =~ s/content="\w+ \w+ +\d+ [\d:]+ \d+"//g;
		$html{$r} =~ s/<li>Generated on .*//;
		$html{$r} =~ s/( log entries in ).*/$1/;
	}
	return \%html;
}

mkdir("$tmp/$_") foreach ('merge', 'keep', 'html1', 'html2', 'noreport', 'nofork');

# All files are given to the same run, the last day is not finished
`$cmd -I -J 2 -O $tmp/merge $tmp/*.log`;
is($?, 0, 'Incremental run');
is(scalar(files("$tmp/merge", '08')), 1, 'Files of the first day are merged');
is(scalar(files("$tmp/merge", '09')), 1, 'Files of the second day are merged');
is(scalar(files("$tmp/merge", '10')), 2, 'Files of the current day are not merged');
is(leftover("$tmp/merge"), 0, 'No temporary file is left');
is(queries(glob("$tmp/merge/2026/12/08/*.bin")), 30, 'All queries are in the merged file');

`$cmd -I -J 2 -O $tmp/keep --no-merge $tmp/*.log`;
is(scalar(files("$tmp/keep", '08')), 2, 'Files are not merged with --no-merge');
`$cmd -I -J 2 -O $tmp/noreport --noreport $tmp/*.log`;
is(scalar(files("$tmp/noreport", '08')), 2, 'Files are not merged with --noreport');
`$cmd -I --no-fork -O $tmp/nofork $tmp/08-*.log $tmp/09-*.log; $cmd -I --no-fork -O $tmp/nofork $tmp/10-*.log`;
is(queries(glob("$tmp/nofork/2026/12/08/*.bin")), 30, 'All queries are there with --no-fork');

`$cmd -I -O $tmp/merge -H $tmp/html1 --rebuild; $cmd -I -O $tmp/keep -H $tmp/html2 --rebuild`;
my ($r1, $r2) = (reports("$tmp/html1"), reports("$tmp/html2"));
is(scalar(keys %$r1), 4, 'All reports are built');
ok($r1->{$_} eq $r2->{$_}, "Same report with merged files for $_") foreach (sort keys %$r2);

# Data added later to a finished day
my ($day08) = files("$tmp/merge", '08');
`cp $tmp/keep/2026/12/08/*.bin $tmp/merge/2026/12/08/`;
is(scalar(files("$tmp/merge", '08')), 3, 'Files added to a finished day');
open(my $out, '>>', "$tmp/10-2.log");
print $out "2026-12-10 13:00:00 UTC [1]: user=u,db=app,client=10.0.0.1,sqlstate=00000 LOG:  duration: 1.000 ms  statement: SELECT 1\n";
close($out);
`$cmd -I -O $tmp/merge $tmp/10-2.log`;
is(scalar(files("$tmp/merge", '08')), 1, 'Files are merged again');
is(queries(glob("$tmp/merge/2026/12/08/*.bin")), 60, 'Data added are in the merged file');

####
# Merge interrupted at each step, using the files of 2026-12-08 not merged
####
sub interrupted
{
	my ($name, $list, $remove, $renamed) = @_;
	my $dir = "$tmp/$name";
	`cp -r $tmp/keep $dir; $cmd -o $tmp/$name.bin $tmp/keep/2026/12/08/*.bin`;
	my $day = "$dir/2026/12/08";
	my @files = files($dir, '08');
	if ($list)
	{
		open(my $fh, '>', "$day/.merge.list");
		print $fh join("\n", '2026-12-08-1.bin', @files), "\n";
		close($fh);
	}
	unlink("$day/$_") foreach (splice(@files, 0, $remove));
	rename("$tmp/$name.bin", $renamed ? "$day/2026-12-08-1.bin" : "$day/.merge.tmp");
	`$cmd -I -O $dir --day-report 2026-12-08`;
	is(queries(glob("$day/*.bin")) . '/' . leftover($dir), '30/0', "Recovery of a merge interrupted $name");
}
interrupted('before_list', 0, 0, 0);
interrupted('after_list', 1, 0, 0);
interrupted('during_removal', 1, 1, 0);
interrupted('before_rename', 1, 2, 0);
interrupted('after_rename', 1, 2, 1);

# A file that can not be read: nothing is removed
`cp -r $tmp/keep $tmp/broken`;
my ($first) = glob("$tmp/broken/2026/12/08/*.bin");
truncate($first, (-s $first) / 2);
mkdir("$tmp/broken/2026/11");
rename("$tmp/broken/2026/12/08", "$tmp/broken/2026/11/08");
(my $verbose = $cmd) =~ s/ -q / --no-progressbar /;
my $ret = `$verbose -I -O $tmp/broken $tmp/10-2.log 2>&1`;
is($?, 0, 'A merge that fails is not fatal');
like($ret, qr/files of 2026-11-08 are not merged/, 'The error is reported');
is(scalar(() = glob("$tmp/broken/2026/11/08/*.bin")) . '/' . leftover("$tmp/broken"), '2/0', 'Files are not removed when the merge fails');
