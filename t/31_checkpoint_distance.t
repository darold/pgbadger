use Test::More tests => 3;
use JSON::XS;
use File::Temp qw(tempdir);

# The distance and the estimate of a checkpoint must be counted once in the
# peaks of the checkpoints.

my $tmp = tempdir('pgbadger_checkpoint_XXXX', TMPDIR => 1, CLEANUP => 1);
open(my $fh, '>', "$tmp/pg.log") or die "can't write $tmp/pg.log: $!";
print $fh '2026-12-23 10:00:00 UTC [100]: LOG:  checkpoint complete: wrote 8279 buffers (50.5%); 0 WAL file(s) added, 0 removed, 0 recycled; write=2.277 s, sync=0.194 s, total=2.532 s; sync files=13, longest=0.175 s, average=0.014 s; distance=102400 kB, estimate=204800 kB', "\n";
close($fh);

my $cmd = "perl pgbadger -q -f stderr -p '%t [%p]: ' -o - ";
my $peak = decode_json(`$cmd -x json $tmp/pg.log`)->{overall_checkpoint}{peak}{'2026-12-23 10:00:00'};
is($peak->{distance}, 102400, 'Distance of the checkpoint');
is($peak->{estimate}, 204800, 'Estimate of the checkpoint');
like(`$cmd -x html $tmp/pg.log`, qr{>100\.00 Mo</span> <span class="figure-label">Distance Peak<}, 'Distance peak in the HTML report');
