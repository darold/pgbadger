use strict;
use warnings;
use utf8;
use Test::More;

# Non regression tests of the normalization of queries, the expected results
# have been computed with pgBadger v13.4 before the changes made to speed up
# normalize_query(). The function is extracted from the pgbadger script.

open(my $fh, '<', 'pgbadger') or die "FATAL: can not open pgbadger, $!\n";
my $src = do { local $/; <$fh> };
close($fh);
my $code = '';
foreach my $s ('remove_alias', 'remove_block_comments', 'normalize_query') {
	$src =~ /(^sub $s\n\{.*?^\}\n)/ms or die "FATAL: function $s not found\n";
	$code .= $1;
}
our $keep_comments = 0;
our $anonymize = 0;
eval "$code; 1" or die "FATAL: can not compile normalize_query(), $@\n";

my @tests = (
	[0, "SELECT * FROM t WHERE a ?? b AND id = 1", "select * from t where a ? b and id = ?"],
	[0, "SELECT data ?| array['a'] FROM t WHERE x ?? 'k' AND y = ?", "select data ?| array[?] from t where x ? ? and y = ?"],
	[0, "SELECT \"Users\".\"Id\", \"Users\".\"Name\" FROM \"public\".\"Users\" WHERE \"Users\".\"Id\" = 42", "select \"Users\".\"Id\", \"Users\".\"Name\" from \"public\".\"Users\" where \"Users\".\"Id\" = ?"],
	[0, "SELECT \"t0\".\"col_1\", \"t1\".\"Col 2\" FROM \"T0\" \"t0\" JOIN \"t1\" ON \"t1\".\"id\" = \"t0\".\"ref_3\" WHERE \"t0\".x = -5", "select \"t0\".\"col_1\", \"t1\".\"Col 2\" from \"T0\" \"t0\" join \"t1\" on \"t1\".\"id\" = \"t0\".\"ref_3\" where \"t0\".x = ?"],
	[0, "SELECT \"a b\", \"X\$1\", \"0x1f\" FROM t WHERE c = \$1 AND d = 0x1F AND e = '0x10'", "select \"a b\", \"X\$1\", \"0x1f\" from t where c = ? and d = ?x1f and e = ?"],
	[0, "SELECT \"a\"\"b\" FROM \"T\"\"X\" WHERE v = 1", "select \"a\"\"b\" from \"T\"\"X\" where v = ?"],
	[0, "select \"MyCol\"1, \"x\"-2, \"y\" 3 from t", "select \"MyCol\"?, \"x\"?, \"y\" ? from t"],
	[0, "SELECT a,\tb\n FROM t\r\n WHERE c = 1\f AND d = 2\x{0b} AND e = 3   ;  ", "select a, b from t where c = ? and d = ? and e = ?;"],
	[0, "SELECT a AS \"My Alias\", b AS \"it's\", c as \"Other\" FROM t WHERE z IN ('a', 'b', 'c')", "select a AS \"My Alias\", b as \"it?a?b?c')"],
	[0, "SELECT x FROM t WHERE y IN (1, 2, 3) AND z IN( 4 ,5 ) AND w in (\$1, \$2)", "select x from t where y in (...) and z in (...) and w in (...)"],
	[0, "DECLARE \"MyCursor\" CURSOR FOR SELECT 1; FETCH NEXT FROM \"MyCursor\"; CLOSE \"MyCursor\"; DEALLOCATE \"stmt_1\"", "declare \"...\" cursor for select ?; fetch next from \"...\" close \"...\"; deallocate \"...\""],
	[0, "declare c1 cursor for select 1", "declare \"...\" cursor for select ?"],
	[0, "fetch next from c2", "fetch next from \"...\""],
	[0, "close c3", "close \"...\""],
	[0, "deallocate pdo_stmt_00000001", "deallocate \"...\""],
	[0, "BEGIN; UPDATE t SET a = NULL WHERE b = NULL AND c =null", "update t set a = ? where b = ? and c = ?"],
	[0, "  begin ;  ", "begin;"],
	[0, "SELECT /* hint */ a FROM t /* \"Quoted\" 1 */ WHERE b = 2 -- comment 3\n AND c = 4", "select a from t where b = ? and c = ?"],
	[0, "SELECT /* outer /* inner */ still comment */ a FROM t WHERE b = 1", "select a from t where b = ?"],
	[0, "SELECT /* a /* b /* c */ d */ e */ f FROM t", "select f from t"],
	[0, "SELECT 'it''s', E'a\\'b', 'c\\d' FROM t", "select ?, e?, ? from t"],
	[0, "SELECT ESCPQUOTE, \"EscapeMe\" FROM t WHERE x = 'a\\'b'", "select \\', \"\\\" from t where x = ?"],
	[0, "SELECT %%OBJNAME0%%, \"Real\" FROM t", "select \"Real\", \"Real\" from t"],
	[0, "SELECT %sqlident0%, \"Real1\" FROM t WHERE a = 1", "select \"Real1\", \"Real1\" from t where a = ?"],
	[0, "SELECT \"unclosed FROM t WHERE a = 1", "select \"unclosed from t where a = ?"],
	[0, "SELECT \"Ok\" FROM \"unclosed WHERE A = 1", "select \"Ok\" from \"unclosed where a = ?"],
	[0, "SELECT \"\x{c3}\x{89}T\x{c3}\x{89}\", '\x{c3}\x{80}\x{c3}\x{89}', \"Stra\x{c3}\x{9f}e\" FROM \"T\x{c3}\x{a2}ble\" WHERE \"Num1\" = 1", "select \"\x{c3}\x{89}T\x{c3}\x{89}\", ?, \"Stra\x{c3}\x{9f}e\" from \"T\x{c3}\x{a2}ble\" where \"Num1\" = ?"],
	[0, "SELECT a\x{a0}FROM t WHERE b\x{85}= 1", "select a\x{a0}from t where b\x{85}= ?"],
	[0, "INSERT INTO \"Orders\" (\"Id\", \"CustomerId\", \"Total\") VALUES (1, 2, 3.5), (4, 5, -6.7) RETURNING \"Id\"", "insert into \"Orders\" (\"Id\", \"CustomerId\", \"Total\") values (?, ?, ?.?), (?, ?, ?.?) returning \"Id\""],
	[0, "UPDATE \"public\".\"Accounts\" SET \"Balance\" = \"Balance\" + 10 WHERE \"Id\" IN (1,2,3)", "update \"public\".\"Accounts\" set \"Balance\" = \"Balance\" + ? where \"Id\" in (...)"],
	[0, "SELECT * FROM t WHERE ts > '2024-01-01 00:00:00' AND n BETWEEN 10 AND 20 LIMIT 50 OFFSET 0", "select * from t where ts > ? and n between ? and ? limit ? offset ?"],
	[0, "SELECT \$1::int, \$2::text, \$10", "select ?::int, ?::text, ?"],
	[0, "SELECT a FROM t WHERE b = 'x' ?? 'y'", "select a from t where b = ? ? ?"],
	[0, "select \"A\" as \"B\" from \"C\" as \"D\"", "select \"A\" AS \"B\" from \"C\" AS \"D\""],
	[0, "SELECT \"in\", \"IN\" FROM t WHERE a in \"x\"", "select \"in\", \"IN\" from t where a in \"...\""],
	[0, "SELECT 1;", "select ?;"],
	[0, "select   1 ,  2  ;", "select ? , ?;"],
	[0, "SELECT \"col\" FROM t WHERE \"col\" = 'Value' AND \"Col2\" = 'Other'", "select \"col\" from t where \"col\" = ? and \"Col2\" = ?"],
	[0, "WITH \"Cte1\" AS (SELECT 1 AS \"V\") SELECT \"V\" FROM \"Cte1\"", "with \"Cte1\" as (select ? AS \"V\") select \"V\" from \"Cte1\""],
	[0, "COPY \"MyTable\" (\"A\", \"B\") FROM STDIN", "copy \"MyTable\" (\"A\", \"B\") from stdin"],
	[0, "SELECT \"x\"0x1f, \"y\"\$1, z0x2", "select \"x\"?x1f, \"y\"?, z0x2"],
	[0, "SELECT \"\"", "select \"\""],
	[0, "\"", "\""],
	[0, "SELECT \"a\" \"b\" \"c\" FROM t WHERE \"d\"=1 AND \"e\"='f'", "select \"a\" \"b\" \"c\" from t where \"d\"=? and \"e\"=?"],
	[1, "SELECT * FROM t WHERE a ?? b AND id = 1", "select * from t where a ? b and id = ?"],
	[1, "SELECT data ?| array['a'] FROM t WHERE x ?? 'k' AND y = ?", "select data ?| array[?] from t where x ? ? and y = ?"],
	[1, "SELECT \"Users\".\"Id\", \"Users\".\"Name\" FROM \"public\".\"Users\" WHERE \"Users\".\"Id\" = 42", "select \"Users\".\"Id\", \"Users\".\"Name\" from \"public\".\"Users\" where \"Users\".\"Id\" = ?"],
	[1, "SELECT \"t0\".\"col_1\", \"t1\".\"Col 2\" FROM \"T0\" \"t0\" JOIN \"t1\" ON \"t1\".\"id\" = \"t0\".\"ref_3\" WHERE \"t0\".x = -5", "select \"t0\".\"col_1\", \"t1\".\"Col 2\" from \"T0\" \"t0\" join \"t1\" on \"t1\".\"id\" = \"t0\".\"ref_3\" where \"t0\".x = ?"],
	[1, "SELECT \"a b\", \"X\$1\", \"0x1f\" FROM t WHERE c = \$1 AND d = 0x1F AND e = '0x10'", "select \"a b\", \"X\$1\", \"0x1f\" from t where c = ? and d = ?x1f and e = ?"],
	[1, "SELECT \"a\"\"b\" FROM \"T\"\"X\" WHERE v = 1", "select \"a\"\"b\" from \"T\"\"X\" where v = ?"],
	[1, "select \"MyCol\"1, \"x\"-2, \"y\" 3 from t", "select \"MyCol\"?, \"x\"?, \"y\" ? from t"],
	[1, "SELECT a,\tb\n FROM t\r\n WHERE c = 1\f AND d = 2\x{0b} AND e = 3   ;  ", "select a, b from t where c = ? and d = ? and e = ?;"],
	[1, "SELECT a AS \"My Alias\", b AS \"it's\", c as \"Other\" FROM t WHERE z IN ('a', 'b', 'c')", "select a AS \"My Alias\", b as \"it?a?b?c')"],
	[1, "SELECT x FROM t WHERE y IN (1, 2, 3) AND z IN( 4 ,5 ) AND w in (\$1, \$2)", "select x from t where y in (...) and z in (...) and w in (...)"],
	[1, "DECLARE \"MyCursor\" CURSOR FOR SELECT 1; FETCH NEXT FROM \"MyCursor\"; CLOSE \"MyCursor\"; DEALLOCATE \"stmt_1\"", "declare \"...\" cursor for select ?; fetch next from \"...\" close \"...\"; deallocate \"...\""],
	[1, "declare c1 cursor for select 1", "declare \"...\" cursor for select ?"],
	[1, "fetch next from c2", "fetch next from \"...\""],
	[1, "close c3", "close \"...\""],
	[1, "deallocate pdo_stmt_00000001", "deallocate \"...\""],
	[1, "BEGIN; UPDATE t SET a = NULL WHERE b = NULL AND c =null", "update t set a = ? where b = ? and c = ?"],
	[1, "  begin ;  ", "begin;"],
	[1, "SELECT /* hint */ a FROM t /* \"Quoted\" 1 */ WHERE b = 2 -- comment 3\n AND c = 4", "select /* hint */ a from t /* \"Quoted\" ? */ where b = ? -- comment ? and c = ?"],
	[1, "SELECT 'it''s', E'a\\'b', 'c\\d' FROM t", "select ?, e?, ? from t"],
	[1, "SELECT ESCPQUOTE, \"EscapeMe\" FROM t WHERE x = 'a\\'b'", "select \\', \"\\\" from t where x = ?"],
	[1, "SELECT %%OBJNAME0%%, \"Real\" FROM t", "select \"Real\", \"Real\" from t"],
	[1, "SELECT %sqlident0%, \"Real1\" FROM t WHERE a = 1", "select \"Real1\", \"Real1\" from t where a = ?"],
	[1, "SELECT \"unclosed FROM t WHERE a = 1", "select \"unclosed from t where a = ?"],
	[1, "SELECT \"Ok\" FROM \"unclosed WHERE A = 1", "select \"Ok\" from \"unclosed where a = ?"],
	[1, "SELECT \"\x{c3}\x{89}T\x{c3}\x{89}\", '\x{c3}\x{80}\x{c3}\x{89}', \"Stra\x{c3}\x{9f}e\" FROM \"T\x{c3}\x{a2}ble\" WHERE \"Num1\" = 1", "select \"\x{c3}\x{89}T\x{c3}\x{89}\", ?, \"Stra\x{c3}\x{9f}e\" from \"T\x{c3}\x{a2}ble\" where \"Num1\" = ?"],
	[1, "SELECT a\x{a0}FROM t WHERE b\x{85}= 1", "select a\x{a0}from t where b\x{85}= ?"],
	[1, "INSERT INTO \"Orders\" (\"Id\", \"CustomerId\", \"Total\") VALUES (1, 2, 3.5), (4, 5, -6.7) RETURNING \"Id\"", "insert into \"Orders\" (\"Id\", \"CustomerId\", \"Total\") values (?, ?, ?.?), (?, ?, ?.?) returning \"Id\""],
	[1, "UPDATE \"public\".\"Accounts\" SET \"Balance\" = \"Balance\" + 10 WHERE \"Id\" IN (1,2,3)", "update \"public\".\"Accounts\" set \"Balance\" = \"Balance\" + ? where \"Id\" in (...)"],
	[1, "SELECT * FROM t WHERE ts > '2024-01-01 00:00:00' AND n BETWEEN 10 AND 20 LIMIT 50 OFFSET 0", "select * from t where ts > ? and n between ? and ? limit ? offset ?"],
	[1, "SELECT \$1::int, \$2::text, \$10", "select ?::int, ?::text, ?"],
	[1, "SELECT a FROM t WHERE b = 'x' ?? 'y'", "select a from t where b = ? ? ?"],
	[1, "select \"A\" as \"B\" from \"C\" as \"D\"", "select \"A\" AS \"B\" from \"C\" AS \"D\""],
	[1, "SELECT \"in\", \"IN\" FROM t WHERE a in \"x\"", "select \"in\", \"IN\" from t where a in \"...\""],
	[1, "SELECT 1;", "select ?;"],
	[1, "select   1 ,  2  ;", "select ? , ?;"],
	[1, "SELECT \"col\" FROM t WHERE \"col\" = 'Value' AND \"Col2\" = 'Other'", "select \"col\" from t where \"col\" = ? and \"Col2\" = ?"],
	[1, "WITH \"Cte1\" AS (SELECT 1 AS \"V\") SELECT \"V\" FROM \"Cte1\"", "with \"Cte1\" as (select ? AS \"V\") select \"V\" from \"Cte1\""],
	[1, "COPY \"MyTable\" (\"A\", \"B\") FROM STDIN", "copy \"MyTable\" (\"A\", \"B\") from stdin"],
	[1, "SELECT \"x\"0x1f, \"y\"\$1, z0x2", "select \"x\"?x1f, \"y\"?, z0x2"],
	[1, "SELECT \"\"", "select \"\""],
	[1, "\"", "\""],
	[1, "SELECT \"a\" \"b\" \"c\" FROM t WHERE \"d\"=1 AND \"e\"='f'", "select \"a\" \"b\" \"c\" from t where \"d\"=? and \"e\"=?"],	# Placeholder like strings in the query: placeholders are looked up as
	# hash keys, like in pgBadger v13.4
	[0, "SELECT \"a\"\"b\", %sqlident01% FROM t WHERE x = 1", "select \"a\"\"b\", \"\" from t where x = ?"],
	[1, "SELECT \"a\"\"b\", %sqlident01% FROM t WHERE x = 1", "select \"a\"\"b\", \"\" from t where x = ?"],
);

my @warnings = ();
local $SIG{__WARN__} = sub { push(@warnings, @_) };

foreach my $t (@tests)
{
	$keep_comments = $t->[0];
	my $label = $t->[1];
	$label =~ s/[\r\n\t\f\x{0b}]/ /g;
	is(normalize_query($t->[1]), $t->[2], "keep_comments=$t->[0]: $label");
}

# A double quoted name containing its own placeholder made the restoration
# of the names loop forever.
{
	local $SIG{ALRM} = sub { die "timeout\n" };
	alarm(10);
	my $r = eval { normalize_query('SELECT "%%objname0%%" FROM t') };
	alarm(0);
	ok(defined $r, 'no infinite loop with a name containing its placeholder');
}

is(scalar @warnings, 0, 'no warning') or diag(@warnings);

done_testing();
