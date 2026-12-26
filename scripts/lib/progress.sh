# shellcheck shell=bash
# progress bars. works with bash 3.2, and on a plain linux screen without special letters.

green() { if [ -n "${NO_COLOR:-}" ]; then printf '%s' "$1"; else printf '\033[32m%s\033[0m' "$1"; fi; }
clock() { printf '%d:%02d' $(($1 / 60)) $(($1 % 60)); }

bar() { # percent
  local p=$1 w=40 full
  [ "$p" -ge 0 ] || p=0; [ "$p" -le 100 ] || p=100
  full=$((p * w / 100))
  printf '['; green "$(printf '%*s' "$full" '' | tr ' ' '#')"
  printf '%*s' $((w - full)) '' | tr ' ' '.'; printf '] %3d%%' "$p"
}

# passes data through and shows how much of it went by, on stderr.
# without a terminal it prints a line every 25%.
meter() { # total-bytes what
  if ! have perl; then cat; return; fi
  perl -e '
    my ($total, $what) = @ARGV; my ($done, $shown, $buf) = (0, -1); my $tty = -t STDERR;
    binmode STDIN; binmode STDOUT; $| = 1; select STDERR; $| = 1; select STDOUT;
    while (1) {
      my $n = sysread(STDIN, $buf, 1048576); defined $n or die "read: $!\n"; last unless $n;
      my $off = 0;
      while ($off < $n) { my $w = syswrite(STDOUT, $buf, $n - $off, $off); defined $w or die "write: $!\n"; $off += $w }
      $done += $n; my $p = $total ? int($done * 100 / $total) : 100; $p = 100 if $p > 100;
      if ($tty) { next if $p == $shown; $shown = $p; my $f = int($p * 40 / 100);
        printf STDERR "\r  [%s%s] %3d%%  %s\033[K", "#" x $f, "." x (40 - $f), $p, $what }
      elsif (int($p / 25) > $shown) { $shown = int($p / 25); print STDERR "$what: ", $shown * 25, "%\n" if $shown }
    }
    print STDERR "\n" if $tty;' "$1" "$2"
}
