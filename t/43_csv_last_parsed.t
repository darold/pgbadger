use Test::More;
use File::Temp qw(tempdir);

eval { require Text::CSV_XS; 1 }
	or plan skip_all => 'Text::CSV_XS is required for csvlog parsing';

plan tests => 4;

# A csvlog is always read from the start of the file, the offset saved in the
# last parsed file does not apply to it. When the format was autodetected the
# offset was used to look for new lines and the csvlog was always skipped as
# already parsed, for instance after log_destination was changed from stderr
# to csvlog.

my $tmp = tempdir('pgbadger_csvlast_XXXX', TMPDIR => 1, CLEANUP => 1);

sub add_lines
{
	my ($first, $last) = @_;

	open(my $out, '>>', "$tmp/postgresql.csv") or die "can't write $tmp/postgresql.csv: $!";
	foreach my $i ($first .. $last)
	{
		printf $out qq{2026-12-08 11:%02d:%02d.000 UTC,"joe","app",%d,"[local]",6936b2c0.%x,1,"SELECT",2026-12-08 10:00:00 UTC,3/1,0,LOG,00000,"duration: 1.000 ms  statement: SELECT %d",,,,,,,,,"psql","client backend",,0\n}, int($i/60), $i % 60, $i, $i, $i;
	}
	close($out);
}

sub count_queries
{
	my $opt = shift;

	my ($count) = `perl pgbadger -q $opt --pid-dir $tmp --last-parsed $tmp/last_parsed -x txt -o - $tmp/postgresql.csv` =~ /^Number of queries: ([\d,]+)$/m;
	$count =~ s/,//g if (defined $count);
	return $count || 0;
}

foreach my $opt ('', '-f csv')
{
	unlink("$tmp/postgresql.csv");
	add_lines(1, 100);

	# Last parsed line with an offset, as saved after a stderr log
	open(my $out, '>', "$tmp/last_parsed") or die "can't write $tmp/last_parsed: $!";
	print $out "2026-12-08 11:01:00\t5000\t2026-12-08 11:01:00 UTC [1]: LOG:  duration: 1.000 ms  statement: SELECT 1\n";
	close($out);

	my $mode = $opt || 'autodetected format';
	is(count_queries($opt), 40, "csvlog parsed after the saved date with $mode");
	add_lines(101, 150);
	is(count_queries($opt), 50, "new csvlog lines parsed with $mode");
}
