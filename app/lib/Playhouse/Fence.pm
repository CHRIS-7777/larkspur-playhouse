package Playhouse::Fence;
use Mojo::Base -strict, -signatures;
use Cwd qw(realpath);
use Mojo::URL;
use Socket qw(getaddrinfo getnameinfo NI_NUMERICHOST SOCK_STREAM);

# Lab containment. Keeps every exercise inside this container.

my %OPEN = map { $_ => 1 } qw(/etc/passwd /etc/hosts);
sub readable ($path, $base) {
  return undef if $path =~ /\0/;
  my $real = realpath($path) // return undef;
  return undef unless -f $real;
  return $real if $OPEN{$real} || index($real, realpath($base) . '/') == 0;
  return undef;
}

# Returns the text to open, or undef when it is refused.
sub sheet ($name) {
  return undef if $name =~ /[\0`<>\$]/;
  if ($name =~ /\|\s*$/) {
    my @run = grep {/\S/} split /[;&|\n]+/, $name;
    my @ok;
    for my $part (@run) {
      if ($part =~ /^\s*(id|whoami|pwd|uname)((?:\s+-[a-z]+)?)\s*$/) { push @ok, "$1$2" }
      elsif ($part !~ /^\s*[\w.\-]*\s*$/)                           { return undef }
    }
    return (@ok ? join('; ', @ok) : 'true') . ' |';
  }
  return undef if $name =~ m{[|/]} || $name =~ /^\s*[+]/;
  return $name;
}

# Loopback and private networks only.
sub reachable ($host) {
  $host =~ s/^\[|\]$//g;
  my ($err, @found) = getaddrinfo($host, '', {socktype => SOCK_STREAM});
  return 0 if $err || !@found;
  for my $a (@found) {
    my ($e, $ip) = getnameinfo($a->{addr}, NI_NUMERICHOST);
    return 0 if $e;
    $ip =~ s/^::ffff://i;
    return 0 unless $ip =~ /^(?:127\.|0\.0\.0\.0$|10\.|192\.168\.|172\.(?:1[6-9]|2\d|3[01])\.)/ || $ip eq '::1' || $ip eq '::';
  }
  return 1;
}

1;
