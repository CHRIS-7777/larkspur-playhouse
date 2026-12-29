package Playhouse::Controller::Crew;
use Mojo::Base 'Mojolicious::Controller', -signatures;
use Playhouse::Store qw(db stamp seats_for);
use Playhouse::Fence;

my $CUES = '/srv/playhouse/content/cues';

sub _rows ($sql, @bind) { return db()->selectall_arrayref($sql, {Slice => {}}, @bind) }
sub _coming () {
  my $list = _rows('SELECT p.*, s.title, s.ink, s.tint FROM performances p JOIN shows s ON s.id = p.show_id WHERE p.starts > ? ORDER BY p.starts LIMIT 8', stamp());
  for my $p (@$list) {
    ($p->{sold}, $p->{taken}) = db()->selectrow_array('SELECT COUNT(*), COALESCE(SUM(price), 0) FROM tickets WHERE performance_id = ?', undef, $p->{id});
    $p->{seats} = @{seats_for($p->{space})};
  }
  return $list;
}

sub tonight ($c) { $c->render('door/tonight', title => 'Stage door', list => _coming()) }

sub door_list ($c) {
  my $coming = _coming();
  my $id = $c->param('performance') // ($coming->[0] ? $coming->[0]{id} : 0);
  my ($p) = @{_rows('SELECT p.*, s.title FROM performances p JOIN shows s ON s.id = p.show_id WHERE p.id = ?', $id)};
  return $c->reply->not_found unless $p;
  my $list = _rows(q{SELECT order_ref, holder, GROUP_CONCAT(seat, ', ') AS seats, COUNT(*) AS n FROM tickets WHERE performance_id = ? GROUP BY order_ref, holder ORDER BY holder}, $id);
  $c->render('door/door_list', title => 'Door list', p => $p, list => $list, coming => $coming);
}

sub cues ($c) {
  my @sheets = sort map { s{.*/}{}r } glob "$CUES/*.cue";
  my $name = $c->param('sheet') // $sheets[0];
  my ($text, $problem);
  my $open = Playhouse::Fence::sheet($name);
  if (!defined $open) { $problem = "Couldn't open that cue sheet." }
  else {
    chdir $CUES;
    if (open my $fh, $open) { local $/; $text = <$fh>; close $fh }
    else                    { $problem = "Couldn't open $name: $!" }
    chdir '/srv/playhouse';
  }
  $c->render('door/cues', title => 'Cue sheets', sheets => \@sheets, name => $name, words => $text, problem => $problem);
}

sub house_log ($c) {
  my $kind = $c->param('kind') // '';
  my $list = _rows(q{SELECT * FROM house_log WHERE (? = '' OR kind = ?) ORDER BY at DESC, id DESC LIMIT 200}, $kind, $kind);
  $c->render('door/log', title => 'House log', list => $list, kind => $kind);
}

sub messages ($c) { $c->render('door/messages', title => 'Messages', list => _rows('SELECT * FROM messages ORDER BY at DESC, id DESC LIMIT 100')) }

sub people ($c) {
  return $c->render('door/closed', status => 403) unless $c->me->{role} eq 'manager';
  $c->render('door/people', title => 'People', list => _rows(q{SELECT id, name, email, role, phone, town, two_step, joined FROM patrons ORDER BY role != 'manager', role != 'crew', name}));
}

sub reports ($c) {
  my $me = $c->me;
  my $allowed = $me && $me->{role} eq 'manager';
  $c->res->headers->location('/sign-in?next=/stage-door/reports') unless $allowed;
  my $sales = _rows('SELECT s.title, COUNT(*) AS seats, SUM(t.price) AS taken FROM tickets t JOIN performances p ON p.id = t.performance_id JOIN shows s ON s.id = p.show_id GROUP BY s.id ORDER BY taken DESC');
  my $top = _rows('SELECT pa.name, pa.email, pa.phone, COUNT(*) AS seats, SUM(t.price) AS spent FROM tickets t JOIN patrons pa ON pa.id = t.patron_id GROUP BY pa.id ORDER BY spent DESC LIMIT 10');
  $c->render('door/reports', title => 'Reports', sales => $sales, top => $top, status => $allowed ? 200 : 302);
}

1;
