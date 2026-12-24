use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

eval { require Text::CSV_XS; 1 }
	or plan skip_all => 'Text::CSV_XS is required for csvlog parsing';

# Names, bind parameters and plans come from the logs, they must be displayed
# as is in the HTML report and not be interpreted by the browser.

my $dir = tempdir(CLEANUP => 1);
my $value = q{<svg/onload=x()>'+x()+'"\\&lt;};

my @logs = (
	[ 'LOG', "connection authorized: user=u$value database=d$value" ],
	[ 'LOG', 'duration: 1500.000 ms  statement: select 1 where a<5' ],
	[ 'LOG', 'duration: 900.000 ms  parse s1: select $1' ],
	[ 'LOG', 'duration: 900.000 ms  bind s1: select $1', "Parameters: \$1 = 'p$value'" ],
	[ 'LOG', "duration: 2500.000 ms  plan:\nQuery Text: select 2;\nSeq Scan on t  (cost=0.00..1.00 rows=1 width=4)\n  Filter: (x = 'f$value'::text)" ],
	[ 'FATAL', "password authentication failed for user \"u$value\"" ],
	[ 'LOG', 'temporary file: path "base/pgsql_tmp/pgsql_tmp100.0", size 900000', '', "select 3 PL/pgSQL function i$value" ],
	[ 'LOG', "automatic analyze of table \"d1.public.t$value\" system usage: CPU: user: 0.10 s, system: 0.02 s, elapsed: 2.40 s" ],
);
open(my $fh, '>', "$dir/in.csv") or die $!;
foreach my $i (0 .. $#logs)
{
	my ($level, $message, $detail, $query) = @{$logs[$i]};
	print $fh join(',', map { '"' . s/"/""/gr . '"' } "2026-12-24 10:00:0$i.000 UTC", "u$value", "d$value", 100, '10.0.0.1:55', '6a.64', $i + 1, 'SELECT',
		'2026-12-24 10:00:00 UTC', '1/1', 0, $level, '00000', $message, $detail || '', ('') x 4, $query || '', '', '', "a$value", 'client backend', '', 0), "\n";
}
close($fh);

# Also with the statistics saved in a binary file
foreach my $opt ("-f csv -o $dir/out.html $dir/in.csv", "-f csv -o $dir/out.bin $dir/in.csv", "-f binary -o $dir/out.html $dir/out.bin")
{
	is(system("$^X pgbadger -q --pid-dir $dir $opt"), 0, 'report ' . ($opt =~ /^-f (\w+) -o .*\.(\w+) /)[1]);
	next if ($opt !~ /out\.html/);
	open(my $in, '<', "$dir/out.html") or die $!;
	my $html = do { local $/; <$in> };
	close($in);

	ok($html !~ /<svg/, 'no tag from the logs');
	(my $escaped = $value) =~ s/([&<>"'\\])/'&#' . ord($1) . ';'/ge;
	ok($html =~ /\['u\Q$escaped\E', 1\]/, 'user in the charts');
	foreach my $k ('u', 'd', 'p', 'f', 't', 'i') {
		ok($html =~ /$k\Q$escaped\E/, "value $k");
	}
	ok($html !~ />lt</, 'a normalized "a<?" is still displayed');
}

# Query id and SQL state are also found in an application name
open($fh, '>', "$dir/in.log") or die $!;
print $fh "2026-12-24 10:00:00 UTC [100]: user=u,db=d,app=queryid=q$value LOG:  duration: 1500.000 ms  statement: select 1\n";
print $fh "2026-12-24 10:00:01 UTC [100]: user=u,db=d,app=state=s$value ERROR:  division by zero\n";
close($fh);
my $html = `$^X pgbadger -q --pid-dir $dir -f stderr -x html -o - $dir/in.log`;
ok($html =~ /Queryid:.*q&#60;svg.*Code:.*s&#60;svg/s, 'query id and SQL state');
ok($html !~ /<svg/, 'no tag from the application name');

# The prettifier restores some parts of the queries after the escaping, and the
# times of a vacuum or analyze can be any text
my @queries = (
	'select 1 /* negator=< negator0svg/onload=x()> */',
	'drop operator < (int,int); /* "<"svg/onload=x()> */',
	'create function f() returns int as < aaa < language plperl; /* CODEPART0CODEPARTsvg/onload=x()> */',
	'drop operator > (int, int)',
	'select "x"" onmouseover=x() y" from t',
	"select '<?php' where a<5",
);
open($fh, '>', "$dir/in.log") or die $!;
foreach my $i (0 .. $#queries) {
	print $fh "2026-12-24 10:00:0$i UTC [100]: user=u,db=d LOG:  duration: 150$i.000 ms  statement: $queries[$i]\n";
}
print $fh qq{2026-12-24 10:00:08 UTC [100]: user=,db= LOG:  automatic vacuum of table "d1.public.t": index scans: 1\n},
	"\tsystem usage: CPU: user: 0.10 s, system: 0.02 s, elapsed: 9<svg/onload=x()> s\n";
print $fh qq{2026-12-24 10:00:09 UTC [100]: user=,db= LOG:  automatic analyze of table "d1.public.t"},
	" system usage: CPU: user: 0.10 s, system: 8<svg/onload=x()> s, elapsed: 0.20 s\n";
close($fh);
foreach my $opt ('', '--no-prettify')
{
	$html = `$^X pgbadger -q --pid-dir $dir -f stderr $opt -x html -o - $dir/in.log`;
	ok($html !~ /<svg|<[^<>]* onmouseover=/, "no tag from the queries $opt");
	ok($html !~ /<\?/, "no hidden text $opt");
}

done_testing();
