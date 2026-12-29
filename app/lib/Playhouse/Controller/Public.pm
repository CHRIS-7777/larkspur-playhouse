package Playhouse::Controller::Public;
use Mojo::Base 'Mojolicious::Controller', -signatures;
use Mojo::File qw(path);
use Playhouse::Store qw(db stamp seats_for);
use Playhouse::Fence;

my $CONTENT = path('/srv/playhouse/content');
my $LISTING = 'SELECT p.*, s.title, s.slug, s.genre, s.tagline, s.ink, s.tint, s.running FROM performances p JOIN shows s ON s.id = p.show_id';

sub _rows ($sql, @bind) { return db()->selectall_arrayref($sql, {Slice => {}}, @bind) }

sub home ($c) {
  my $shows = _rows('SELECT s.*, MIN(p.starts) AS first, MAX(p.starts) AS last, MIN(p.price_from) AS price FROM shows s JOIN performances p ON p.show_id = s.id WHERE p.starts > ? GROUP BY s.id ORDER BY first', stamp());
  my $next = _rows("$LISTING WHERE p.starts > ? ORDER BY p.starts LIMIT 7", stamp());
  $_->{left} = @{seats_for($_->{space})} - db()->selectrow_array('SELECT COUNT(*) FROM tickets WHERE performance_id = ?', undef, $_->{id}) for @$next;
  $c->render('home', shows => $shows, next => $next, title => 'Larkspur Playhouse');
}

sub whats_on ($c) {
  my $q = $c->param('q') // '';
  my $like = '%' . ($q =~ s/([%_\\])/\\$1/gr) . '%';
  my $list = _rows("$LISTING WHERE p.starts > ? AND (s.title LIKE ? ESCAPE '\\' OR s.author LIKE ? ESCAPE '\\' OR s.tagline LIKE ? ESCAPE '\\') ORDER BY p.starts", stamp(), ($like) x 3);
  $c->render('whats_on', list => $list, q => $q, inks => _rows('SELECT slug, ink, tint FROM shows'), title => "What's on");
}

sub _missing_show ($c, $slug) {
  my $wanted = substr($slug =~ tr/-/ /r, 0, 160);
  $c->render('no_show', status => 404, wanted => $c->tidy($wanted), title => 'Show not found');
}

sub show ($c) {
  my $slug = $c->stash('slug');
  my $s = db()->selectrow_hashref('SELECT * FROM shows WHERE slug = ?', undef, $slug) or return _missing_show($c, $slug);
  my $perf = _rows("$LISTING WHERE s.id = ? AND p.starts > ? ORDER BY p.starts", $s->{id}, stamp());
  my $all  = @{$perf} ? scalar @{seats_for($perf->[0]{space})} : 0;
  my %sold = map { @$_ } @{db()->selectall_arrayref('SELECT performance_id, COUNT(*) FROM tickets GROUP BY performance_id')};
  $_->{left} = $all - ($sold{$_->{id}} // 0) for @$perf;
  $c->render('show', s => $s, performances => $perf, title => $s->{title});
}

sub programme ($c) {
  my $slug = $c->stash('slug');
  my $s = db()->selectrow_hashref('SELECT * FROM shows WHERE slug = ?', undef, $slug) or return _missing_show($c, $slug);
  my $dir = $CONTENT->child('programmes', $s->{slug});
  my ($found, $lang, $missed);
  for my $want (split /\s*,\s*/, $c->req->headers->accept_language // '') {
    $want =~ s/\s*;.*//;
    next if $want eq '' || $want eq '*';
    for my $try ($want, $want =~ /^([a-z]{2,3})-/i) {
      my $file = Playhouse::Fence::readable("$dir/$try", $dir) or next;
      ($found, $lang) = ($file, $try);
      last;
    }
    last if $found;
    $missed //= $want;
  }
  ($found, $lang) = ("$dir/en", 'en') unless $found;
  open my $fh, '<:encoding(UTF-8)', $found or die "Programme $found: $!";
  my $text = do { local $/; <$fh> };
  $c->res->headers->header('Content-Language' => $lang =~ s/[\r\n]//gr);
  $c->res->headers->vary('Accept-Language');
  $c->render('programme', s => $s, words => $text, missed => ($lang eq 'en' ? $missed : undef), title => "$s->{title}: programme");
}

sub seats ($c) {
  my ($p) = @{_rows("$LISTING WHERE p.id = ?", $c->stash('id'))};
  return $c->reply->not_found unless $p;
  $c->render('seats', p => $p, title => "Choose seats: $p->{title}");
}

sub archive ($c) { $c->render('archive', title => 'Archive') }
sub visit_info ($c) { $c->render('visit', title => 'Visit us') }
sub friends ($c) { $c->render('friends', title => 'Friends of the Playhouse') }
sub contact ($c) { $c->render('contact', title => 'Contact', form => {}, problem => undef) }

sub send_message ($c) {
  my %f = map { $_ => ($c->param($_) // '') =~ s/^\s+|\s+$//gr } qw(name email topic body);
  if (grep { $f{$_} eq '' } qw(name email body) or $f{email} !~ /^[^\s@]+@[^\s@]+\.[^\s@]+$/) {
    return $c->render('contact', status => 422, title => 'Contact', form => \%f, problem => 'Please give your name, a full email address and a message.');
  }
  db()->do('INSERT INTO messages (at, name, email, topic, body) VALUES (?,?,?,?,?)', undef, stamp(), map { substr $_, 0, 1500 } @f{qw(name email topic body)});
  $c->notice('Thank you. Your message is with the box office, who reply within two working days.');
  $c->redirect_to('/contact');
}

sub plaques ($c) {
  my $wall = _rows('SELECT seat, dedication FROM plaques ORDER BY seat');
  my %has = map { $_->{seat} => 1 } @$wall;
  $c->render('plaques', wall => $wall, free => [grep { !$has{$_->{seat}} } @{seats_for('Main House')}], title => 'Name a seat');
}

sub add_plaque ($c) {
  my $me = $c->me or return $c->redirect_to('/sign-in?next=/name-a-seat');
  my $seat = $c->param('seat') // '';
  my $text = $c->tidy(($c->param('dedication') // '') =~ s/^\s+|\s+$//gr);
  my $bad = !(grep { $_->{seat} eq $seat } @{seats_for('Main House')}) ? 'Choose a seat from the list.'
    : !length $text ? 'Write a dedication for your plaque.'
    : length $text > 80 ? 'A plaque has room for 80 characters.'
    : db()->selectrow_array('SELECT 1 FROM plaques WHERE seat = ?', undef, $seat) ? "Seat $seat already has a plaque." : undef;
  if ($bad) { $c->notice($bad, 'bad') }
  else {
    db()->do('INSERT INTO plaques (seat, dedication, patron_id, added) VALUES (?,?,?,?)', undef, $seat, $text, $me->{id}, stamp());
    $c->notice("Thank you. Seat $seat is yours. The box office will be in touch about payment and engraving.");
  }
  $c->redirect_to('/name-a-seat');
}

sub status ($c) { $c->render('status', title => 'Service status') }

sub press ($c) {
  if ($c->req->method eq 'POST') {
    if (($c->param('passcode') // '') eq 'house-lights-down') { $c->keep(press => 1); return $c->redirect_to('/press-room') }
    $c->notice('That passcode is not right.', 'bad');
    return $c->redirect_to('/press-room');
  }
  $c->render($c->visit->{press} ? 'press' : 'press_gate', title => 'Press room');
}

sub media ($c) {
  my @parts = grep { length && $_ ne '.' } split m{/}, $c->stash('where') // '';
  return $c->reply->not_found if grep { $_ eq '..' || /[\0\\]/ } @parts;
  my $target = $CONTENT->child('media', @parts);
  if (-f $target) {
    $c->res->headers->cache_control('max-age=3600');
    return $c->reply->file($target->to_string) if $target =~ /\.svg$/ and $c->res->headers->content_type('image/svg+xml');
    return $c->reply->file($target->to_string);
  }
  return $c->reply->not_found unless -d $target && ($c->req->headers->accept // '') =~ m{application/json};
  my @list = map { {name => $_->basename, type => (-d $_ ? 'folder' : 'file'), size => (-s $_) + 0} } $target->list({dir => 1})->sort->each;
  $c->render(json => \@list);
}

1;
