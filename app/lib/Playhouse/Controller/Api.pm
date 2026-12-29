package Playhouse::Controller::Api;
use Mojo::Base 'Mojolicious::Controller', -signatures;
use Playhouse::Store qw(db reader stamp seats_for);

sub performances ($c) {
  my $db = reader();
  my $sql = 'SELECT p.id, s.title, s.slug, s.genre, p.space, p.starts, p.price_from FROM performances p JOIN shows s ON s.id = p.show_id WHERE p.on_sale = 1 AND p.starts > ' . $db->quote(stamp());
  my $filter = $c->req->query_params->to_hash;
  for my $name (sort keys %$filter) {
    my $value = ref $filter->{$name} ? $filter->{$name}[-1] : $filter->{$name};
    next if $value eq '';
    $sql .= " AND $name = " . $db->quote($value);
  }
  my $rows = eval { $db->selectall_arrayref("$sql ORDER BY p.starts") };
  return $c->render(status => 400, json => {error => 'Unknown filter', detail => $@ =~ s/^DBD::SQLite::db \w+ failed: //r =~ s/\s+$//r}) if $@;
  $c->render(json => {performances => [map { {id => $_->[0], title => $_->[1], slug => $_->[2], genre => $_->[3], space => $_->[4], starts => $_->[5], price_from => $_->[6]} } @$rows]});
}

sub seats ($c) {
  my $p = db()->selectrow_hashref('SELECT * FROM performances WHERE id = ?', undef, $c->stash('id'));
  return $c->render(status => 404, json => {error => 'No such performance'}) unless $p;
  my %sold = map { $_->[0] => 1 } @{db()->selectall_arrayref('SELECT seat FROM tickets WHERE performance_id = ?', undef, $p->{id})};
  my %plaque = $p->{space} eq 'Main House' ? map { @$_ } @{db()->selectall_arrayref('SELECT seat, dedication FROM plaques')} : ();
  $c->render(json => {space => $p->{space}, seats => [map { {%$_, sold => ($sold{$_->{seat}} ? \1 : \0), $plaque{$_->{seat}} ? (plaque => $plaque{$_->{seat}}) : ()} } @{seats_for($p->{space})}]});
}

my %SECTION = (
  website => sub { {state => 'ok', note => 'Pages are loading normally'} },
  boxoffice => sub { {state => 'ok', note => 'Booking is open', on_sale => db()->selectrow_array('SELECT COUNT(*) FROM performances WHERE on_sale = 1 AND starts > ?', undef, stamp())} },
  cards => sub { {state => 'ok', note => 'Card payments are being taken'} },
  letters => sub { {state => 'slow', note => 'Letters may take a few minutes'} },
  runtime => sub { {state => 'ok', started => $^T, pid => $$, settings => {map { $_ => $ENV{$_} } sort keys %ENV}} },
);
sub status ($c) {
  my @want = grep {length} split /,/, $c->param('show') // 'website';
  for (@want) { return $c->render(status => 400, json => {error => "No section called $_", sections => [sort keys %SECTION]}) unless $SECTION{$_} }
  $c->render(json => {map { $_ => $SECTION{$_}->() } @want});
}

sub _cors ($c) {
  my $h = $c->res->headers;
  my $origin = $c->req->headers->origin // '';
  $h->header('Access-Control-Allow-Origin' => $origin =~ m{^https?://(?:www|tickets)\.larkspurplayhouse\.example} ? $origin : 'https://tickets.larkspurplayhouse.example');
  $h->header('Access-Control-Allow-Credentials' => 'true');
  $h->vary('Origin');
}

sub _who ($c) {
  my $p = $c->holder and return $c->holder;
  $c->render(status => 401, json => {error => 'Sign in first'});
  return undef;
}

sub patron ($c) {
  _cors($c);
  my $p = _who($c) or return;
  my $tickets = db()->selectall_arrayref('SELECT t.id AS ticket, s.title, p.starts, t.seat FROM tickets t JOIN performances p ON p.id = t.performance_id JOIN shows s ON s.id = p.show_id WHERE t.patron_id = ? ORDER BY p.starts LIMIT 50', {Slice => {}}, $p->{id});
  $c->render(json => {(map { $_ => $p->{$_} } qw(name email phone town role)), news => $p->{news} ? \1 : \0, reminders => $p->{reminders} ? \1 : \0, two_step => $p->{two_step} ? \1 : \0, tickets => $tickets});
}

sub patron_options ($c) {
  _cors($c);
  $c->res->headers->header('Access-Control-Allow-Methods' => 'GET');
  $c->rendered(204);
}

sub _flag ($v) { return $v && "$v" ne 'false' ? 1 : 0 }

sub preferences ($c) {
  my $p = _who($c) or return;
  my $in = $c->req->json;
  return $c->render(status => 400, json => {error => 'Send JSON'}) unless ref $in eq 'HASH';
  for my $k (qw(news reminders)) { db()->do("UPDATE patrons SET $k = ? WHERE id = ?", undef, _flag($in->{$k}), $p->{id}) if exists $in->{$k} }
  $c->render(json => {saved => \1});
}

sub two_step ($c) {
  my $p = _who($c) or return;
  my $in = $c->req->json;
  return $c->render(status => 400, json => {error => 'Send JSON'}) unless ref $in eq 'HASH' && exists $in->{on};
  return $c->render(status => 409, json => {error => 'Turn this on from the security page'}) if _flag($in->{on});
  db()->do("UPDATE patrons SET two_step = 0, two_step_key = '' WHERE id = ?", undef, $p->{id});
  $c->render(json => {two_step => \0});
}

1;
