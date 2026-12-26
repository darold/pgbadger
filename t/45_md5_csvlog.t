use strict;
use warnings;
use utf8;
use Test::More;
use File::Glob qw(bsd_glob);
use File::Temp qw(tempdir);

eval { require Text::CSV_XS; require Digest::MD5; 1 }
	or plan skip_all => 'Text::CSV_XS and Digest::MD5 are required';

plan tests => 5;

# The fields of a csvlog are decoded and Digest::MD5 dies on characters above
# U+00FF. In incremental mode the days after such a query were lost, and with
# --enable-checksum the HTML report was cut.

my $dir = tempdir(CLEANUP => 1);
my @queries = ('select * from été;', 'select * from جدول;');

# The MD5 of the first query is the same as before, the second one is encoded
my $encoded = $queries[1];
utf8::encode($encoded);
my @md5 = sort(Digest::MD5::md5_hex($queries[0]), Digest::MD5::md5_hex($encoded));

# Return the content of the files
sub content
{
	my $str = '';
	foreach my $file (@_)
	{
		open(my $fh, '<', $file) or next;
		$str .= join('', <$fh>);
		close($fh);
	}
	return $str;
}

# Return the different MD5 found by a regexp in a string
sub all_md5
{
	my ($str, $re) = @_;

	my %found = map { $_ => 1 } $str =~ /$re/g;

	return [ sort keys %found ];
}

my $n = 0;
open(my $csv, '>:utf8', "$dir/postgresql.csv") or die $!;
foreach my $day ('2026-12-20', '2026-12-21')
{
	foreach my $q (@queries)
	{
		my $t = sprintf("%s 10:00:%02d", $day, ++$n);
		print $csv qq{$t.000 UTC,"u1","d1",100,"[local]",6b2d.64,$n,"SELECT",$day 09:00:00 UTC,1/1,0,LOG,00000,"duration: 10.000 ms  statement: $q",,,,,,,,,"psql","client backend",,0\n};
	}
}
close($csv);

mkdir("$dir/out");
`perl pgbadger -q -I -f csv -O "$dir/out" --pid-dir "$dir/out" "$dir/postgresql.csv" 2>&1`;
foreach my $day ('20', '21')
{
	my $idx = content(bsd_glob("$dir/out/2026/12/$day/*.idx"));
	is_deeply(all_md5($idx, qr/\t([0-9a-f]{32})$/m), \@md5, "query index of day $day");
}
my ($list) = content("$dir/out/2026/12/21/index.html") =~ /id="time-consuming-queries"(.*?)<div class="analysis-item row"/s;
is(join(' ', ($list || '') =~ m{title="Seen on [^"]*">([^<]+)</span>}g), '1/1 1/1', 'both queries seen the day before');

`perl pgbadger -q -f csv --enable-checksum -o "$dir/out.html" --pid-dir "$dir" "$dir/postgresql.csv" 2>&1`;
my $html = content("$dir/out.html");
is_deeply(all_md5($html, qr/md5: ([0-9a-f]{32})/), \@md5, 'checksum of all queries with --enable-checksum');
ok($html =~ /<\/html>\s*$/, 'the report with --enable-checksum is complete');
