use strict;
use warnings;
use Test::More;

# The normalized form of a query with bind parameters is computed from the
# query with the $N placeholders when the result is the same than with the
# query where the placeholders are replaced by their values. Check that
# normalize_bind_template() returns the same result than normalize_query()
# on the query with the values, or nothing. The functions are extracted
# from the pgbadger script.

open(my $fh, '<', 'pgbadger') or die "FATAL: can not open pgbadger, $!\n";
my $src = do { local $/; <$fh> };
close($fh);
my $code = '';
foreach my $s ('remove_alias', 'remove_block_comments', 'normalize_query', 'bind_template_info', 'normalize_bind_template', 'replace_bind_parameters') {
	$src =~ /(^sub $s\n\{.*?^\}\n)/ms or die "FATAL: function $s not found\n";
	$code .= $1;
}
our $keep_comments = 0;
our $anonymize = 0;
our $bind_template_cache = {};
our $bind_template_cache_old = {};
our $bind_template_cache_size = 0;
our $BIND_TEMPLATE_CACHE_SIZE = 4000;
eval "$code; 1" or die "FATAL: can not compile the functions, $@\n";

sub check
{
	my ($template, $params) = @_;

	my ($query, $nulls) = &replace_bind_parameters($template, $params);
	return (undef, scalar &normalize_query("$query;")) if (!defined $nulls);
	# A template is only used once it has been seen twice
	$bind_template_cache = {};
	$bind_template_cache_old = {};
	$bind_template_cache_size = 0;
	my $first = &normalize_bind_template($template, $nulls);
	return ('used the first time', scalar &normalize_query("$query;")) if (defined $first);
	return (scalar &normalize_bind_template($template, $nulls), scalar &normalize_query("$query;"));
}

# template, parameters, 1 if the template must be used
my @tests = (
	['SELECT * FROM t WHERE id = $1 AND kind = $2', q{$1 = '42', $2 = 'a'}, 1],
	['UPDATE accounts SET balance = balance + $1, updated_at = now() WHERE id = $2', q{$1 = '129110', $2 = '494604'}, 1],
	['SELECT "T"."Id" FROM "public"."T" "T" WHERE "T"."tenant_id" = $1 AND "T"."status" IN ($2, $3) LIMIT $4', q{$1 = '1', $2 = 's1', $3 = 's2', $4 = '10'}, 1],
	['INSERT INTO t (a, b) VALUES ($1, $2)', q{$1 = 'it''s', $2 = ''}, 1],
	['SELECT $1::int + $2::int', q{$1 = '-5', $2 = '0x1f'}, 1],
	['SELECT * FROM t WHERE a = $1 AND b = $2', q{$1 = NULL, $2 = 'x'}, 1],
	['SELECT * FROM t WHERE a =$1', q{$1 = NULL}, 0],
	['INSERT INTO t VALUES ($1, $2)', q{$1 = 'a', $2 = NULL}, 0],
	['SELECT * FROM t WHERE a = $1 -- comment', q{$1 = NULL}, 0],
	['SELECT * FROM t WHERE a = $1', q{$1 = 'a\\b'}, 0],
	['SELECT * FROM t WHERE a = $1', q{$1 = 'say "hi"'}, 0],
	['SELECT * FROM t WHERE a = $1', q{$1 = '/* x'}, 0],
	['SELECT * FROM t WHERE a = $1', q{$1 = 'a, b'}, 0],
	['EXECUTE p ($1)', q{42}, 0],
	['SELECT * FROM t WHERE a = \'$1\'', q{$1 = 'x'}, 0],
	['SELECT "$1" FROM t WHERE a = $1', q{$1 = 'x'}, 0],
	['SELECT * FROM t /* $1 */ WHERE a = $1', q{$1 = 'x'}, 0],
	['SELECT /* outer /* inner */ still comment */ * FROM t WHERE a = $1', q{$1 = 'x'}, 1],
	['SELECT * FROM t WHERE a = $1-5', q{$1 = 'x'}, 0],
	['SELECT * FROM t WHERE a = $1$2', q{$1 = 'x', $2 = 'y'}, 0],
	['SELECT * FROM t WHERE a ?$1', q{$1 = 'x'}, 0],
	['SELECT * FROM t WHERE a = $1/**/0x1f', q{$1 = 'x'}, 0],
	['SELECT "" FROM t WHERE a = $1', q{$1 = 'x'}, 0],
	['SELECT * FROM t WHERE a = $1 AND b = \'it\'\'s\'', q{$1 = 'x'}, 1],
	['SELECT * FROM t WHERE a = $3', q{$1 = 'x'}, 1],
);
foreach my $t (@tests)
{
	my ($r, $e) = &check($t->[0], $t->[1]);
	is($r, ($t->[2]) ? $e : undef, "$t->[0] with $t->[1]");
}

# Random placeholders and values added to queries
srand(5);
my @queries = map { $_->[0] } @tests;
push(@queries,
	q{SELECT a, 'x', "Y" FROM t WHERE b IN (1, 2) AND c = 'it''s' -- end},
	q{''--"x-7*/} . "\n" . q{":1::int" 'DECLARE c1 CURSOR AS "Al'ias"},
	q{0"t2"-7deallocate p-"t2"$-- AS "Al'ias" as AS "Al'ias" $" AS 1:"0%-$-},
	q{SELECT /* "q" 'x */ a FROM "T1" t WHERE t.b = 0x1F AND c = -3 AND d =   NULL},
	"BEGIN; SELECT \$\$a\$\$, E'\\'' FROM t",
);
my @vals = ("'a'", "''", "'a''b'", "'x y'", "'1'", "'-5'", "NULL", "'a, b'", "'\$1'", "'a--b'", "'?'", "'\"q\"'", "'c:\\x'", "42", "'l1\nl2'", "'0x1f'", "'/* c'", "'null'", "'ABC'");
my @before = ('', ' ', '(', ',', '= ', '=', '<', '::', 'x', '"', "'", '?', '-', '1', '$', '[', "=\n ", 'in (', '/*', '--');
my @after = ('', ' ', ')', ',', '::int', 'x', '"', "'", '?', '-1', '1', '0x1', ']', "\n", '/', '*/');
my ($nb, $used, $diff) = (0, 0, 0);
foreach my $i (1 .. 20000)
{
	my $t = $queries[rand @queries];
	my $np = 1 + int(rand(3));
	foreach my $k (1 .. $np) {
		my $pos = int(rand(length($t) + 1));
		substr($t, $pos, 0, $before[rand @before] . '$' . (1 + int(rand($np))) . $after[rand @after]);
	}
	$t =~ s/^\s+//s;
	$t =~ s/[\s;]+$//s;
	my $params = join(', ', map { "\$$_ = " . $vals[rand @vals] } 1 .. $np);
	my ($r, $e) = &check($t, $params);
	$nb++;
	next if (!defined $r);
	$used++;
	if ($r ne $e) {
		$diff++;
		diag("template: $t\nparameters: $params\nexpected: $e\nresult: $r") if ($diff <= 5);
	}
}
is($diff, 0, "$used/$nb random templates normalized like the query with the values");
ok($used > 1000, 'the template is used for enough random queries');

# Cache with two generations: the result must not change when the
# entries are moved between the generations
my @tpl = map { "SELECT c$_, \"T$_\" FROM t$_ WHERE a = \$1 AND b IN (\$2, 3) AND c = 'x'" } 1 .. 300;
my ($ok, $hits) = (1, 0);
foreach my $pass (1 .. 4)
{
	foreach my $t (@tpl, reverse @tpl[0 .. 50])
	{
		my ($query, $nulls) = &replace_bind_parameters($t, q{$1 = NULL, $2 = '5'});
		my $r = &normalize_bind_template($t, $nulls);
		next if (!defined $r);
		$hits++;
		$ok = 0 if ($r ne &normalize_query("$query;"));
	}
}
ok($ok, 'same results with the cache generations');
ok($hits > 50, "cache used ($hits times)");
ok($bind_template_cache_size <= $BIND_TEMPLATE_CACHE_SIZE + 200, 'cache size is bounded');

done_testing();
