package Playhouse;
use Mojo::Base 'Mojolicious', -signatures;
use Mojo::JSON qw(decode_json encode_json);
use Mojo::Util qw(sha1_sum xml_escape);
use Playhouse::Store qw(db stamp);
use Digest::SHA qw(hmac_sha1 sha256_hex);
use POSIX qw(strftime mktime);

use constant COMPANY => 'larkspurplayhouse.example';
my @DAYS   = qw(Sunday Monday Tuesday Wednesday Thursday Friday Saturday);
my @MONTHS = qw(January February March April May June July August September October November December);

sub startup ($self) {
  $self->mode('production');
  $self->log->level('error');
  $self->secrets([sha256_hex(rand() . $$ . time)]);
  $self->max_request_size(1024 * 1024);
  $self->renderer->cache->max_keys(200);
  $self->static->extra({});

  _helpers($self);

  $self->hook(before_dispatch => sub ($c) {
    return unless $c->req->method eq 'POST';
    my $from = $c->req->headers->referrer or return;
    my $host = Mojo::URL->new($from)->host_port // '';
    return if lc $host eq lc($c->req->headers->host // '');
    $c->render('refused', status => 403);
  });
  $self->hook(after_dispatch => sub ($c) {
    my $h = $c->res->headers;
    $h->remove('Server');
    $h->header('X-Frame-Options'        => 'ALLOW-FROM https://tickets.' . COMPANY);
    $h->header('X-Content-Type-Options' => 'nosniff');
    $h->cache_control('no-store') unless $h->cache_control || $c->req->url->path =~ m{^/(assets|media)/};
  });

  my $r = $self->routes;
  $r->get('/')->to('public#home');
  $r->get('/whats-on')->to('public#whats_on');
  $r->get('/shows/#slug')->to('public#show');
  $r->get('/shows/#slug/programme')->to('public#programme');
  $r->get('/performances/<id:num>')->to('public#seats');
  $r->get('/archive')->to('public#archive');
  $r->get('/visit')->to('public#visit_info');
  $r->get('/friends')->to('public#friends');
  $r->get('/name-a-seat')->to('public#plaques');
  $r->post('/name-a-seat')->to('public#add_plaque');
  $r->get('/contact')->to('public#contact');
  $r->post('/contact')->to('public#send_message');
  $r->get('/status')->to('public#status');
  $r->any(['GET', 'POST'] => '/press-room')->to('public#press');
  $r->get('/robots.txt')->to(cb => sub ($c) { $c->render(text => "User-agent: *\nDisallow: /account\nDisallow: /basket\nDisallow: /checkout\n", format => 'txt') });
  $r->get('/media/*where' => {where => ''})->to('public#media');

  $r->get('/sign-in')->to('door#sign_in');
  $r->post('/sign-in')->to('door#check');
  $r->get('/sign-in/code')->to('door#code');
  $r->post('/sign-in/code')->to('door#check_code');
  $r->post('/sign-out')->to('door#sign_out');
  $r->get('/join')->to('door#join_us');
  $r->post('/join')->to('door#create');
  $r->get('/forgotten')->to('door#forgotten');
  $r->post('/forgotten')->to('door#send_link');
  $r->get('/reset/:token')->to('door#new_password');
  $r->post('/reset/:token')->to('door#save_reset');

  $r->get('/basket')->to('basket#show');
  $r->post('/basket/add')->to('basket#add');
  $r->post('/basket/remove')->to('basket#remove');
  $r->post('/basket/code')->to('basket#code');
  $r->post('/basket/friend-card')->to('basket#friend_card');

  my $member = $r->under('/' => sub ($c) {
    return 1 if $c->me;
    $c->redirect_to($c->url_for('/sign-in')->query(next => $c->req->url->path->to_string));
    return undef;
  });
  $member->get('/checkout')->to('basket#checkout');
  $member->post('/checkout')->to('basket#place');
  $member->get('/checkout/return')->to('basket#returned');
  $member->get('/card-desk/:ref')->to('basket#card_desk');
  $member->post('/card-desk/:ref')->to('basket#take_card');
  $member->get('/account')->to('account#tickets');
  $member->post('/account/tickets/send')->to('account#send_ticket');
  $member->get('/account/orders/:ref')->to('account#order');
  $member->get('/account/letters')->to('account#letters');
  $member->get('/account/details')->to('account#details');
  $member->post('/account/details')->to('account#save_details');
  $member->get('/account/security')->to('account#security');
  $member->post('/account/password')->to('account#password');
  $member->post('/account/two-step')->to('account#two_step');
  $member->get('/account/calendar')->to('account#calendar');
  $member->post('/account/calendar')->to('account#check_calendar');

  $r->get('/api/performances')->to('api#performances');
  $r->get('/api/performances/<id:num>/seats')->to('api#seats');
  $r->get('/api/status')->to('api#status');
  $r->get('/api/patron')->to('api#patron');
  $r->options('/api/patron')->to('api#patron_options');
  $r->post('/api/patron/preferences')->to('api#preferences');
  $r->post('/api/patron/two-step')->to('api#two_step');

  $r->get('/stage-door/reports')->to('crew#reports');
  my $crew = $r->under('/stage-door' => sub ($c) {
    my $me = $c->me;
    return 1 if $me && $me->{role} ne 'patron';
    if ($me) { $c->render('door/closed', status => 403) }
    else     { $c->redirect_to($c->url_for('/sign-in')->query(next => $c->req->url->path->to_string)) }
    return undef;
  });
  $crew->get('/')->to('crew#tonight');
  $crew->get('/door-list')->to('crew#door_list');
  $crew->get('/cues')->to('crew#cues');
  $crew->get('/log')->to('crew#house_log');
  $crew->get('/messages')->to('crew#messages');
  $crew->get('/people')->to('crew#people');
}

sub _helpers ($self) {
  $self->helper(company => sub ($c) { COMPANY });

  # visits
  $self->helper(visit => sub ($c) {
    return $c->stash->{'visit.data'} if $c->stash->{'visit.data'};
    my $id = $c->cookie('lp_visit') // '';
    if ($id =~ /^\w{20,64}$/ and my $row = db()->selectrow_arrayref('SELECT data FROM visits WHERE id = ?', undef, $id)) {
      $c->stash('visit.id' => $id);
      return $c->stash->{'visit.data'} = decode_json($row->[0]);
    }
    return $c->stash->{'visit.data'} = {};
  });
  $self->helper(keep => sub ($c, %change) {
    my $data = $c->visit;
    while (my ($k, $v) = each %change) { defined $v ? ($data->{$k} = $v) : delete $data->{$k} }
    if (my $id = $c->stash('visit.id')) { db()->do('UPDATE visits SET data = ?, seen = ? WHERE id = ?', undef, encode_json($data), time, $id) }
    else                                { $c->new_visit }
    return $data;
  });
  $self->helper(new_visit => sub ($c) {
    my $data = $c->visit;
    open my $fh, '<:raw', '/dev/urandom' or die $!;
    read $fh, my $bytes, 20;
    my $id = unpack 'H*', $bytes;
    if (my $old = $c->stash('visit.id')) { db()->do('DELETE FROM visits WHERE id = ?', undef, $old) }
    db()->do('INSERT INTO visits VALUES (?,?,?)', undef, $id, encode_json($data), time);
    $c->stash('visit.id' => $id);
    $c->res->headers->add('Set-Cookie' => "lp_visit=$id; Path=/");
  });
  $self->helper(notice => sub ($c, $text = undef, $kind = 'good') {
    if (defined $text) { $c->keep(notice => [$text, $kind]); return $c }
    my $n = $c->visit->{notice} or return undef;
    $c->keep(notice => undef);
    return $n;
  });

  # people
  $self->helper(holder => sub ($c) {
    return $c->stash->{'visit.holder'} if exists $c->stash->{'visit.holder'};
    my $id = $c->visit->{patron};
    return $c->stash->{'visit.holder'} = $id ? db()->selectrow_hashref('SELECT * FROM patrons WHERE id = ?', undef, $id) : undef;
  });
  $self->helper(me => sub ($c) {
    my $p = $c->holder or return undef;
    return undef if $c->visit->{pending} && $p->{two_step};
    return $p;
  });

  # display
  $self->helper(money => sub ($c, $pence) {
    my $s = sprintf '%.2f', ($pence // 0) / 100;
    $s =~ s/\.00$//;
    1 while $s =~ s/^(\d+)(\d{3})/$1,$2/;
    return "\x{a3}$s";
  });
  $self->helper(date_of => sub ($c, $at, $style = 'long') {
    my ($y, $m, $d, $H, $M) = $at =~ /^(\d+)-(\d+)-(\d+)(?: (\d+):(\d+))?/ or return $at;
    my $w = (localtime mktime(0, 0, 12, $d, $m - 1, $y - 1900))[6];
    my $clock = defined $H ? sprintf('%d.%02d%s', ($H % 12) || 12, $M, $H < 12 ? 'am' : 'pm') : '';
    return $d + 0                                                              if $style eq 'day';
    return substr $DAYS[$w], 0, 3                                              if $style eq 'dow';
    return substr $MONTHS[$m - 1], 0, 3                                        if $style eq 'mon';
    return "$MONTHS[$m - 1] $y"                                                if $style eq 'month';
    return $clock                                                              if $style eq 'clock';
    return ($d + 0) . " $MONTHS[$m - 1] $y"                                    if $style eq 'date';
    return "$DAYS[$w] " . ($d + 0) . " $MONTHS[$m - 1]" . ($clock ? ", $clock" : '');
  });
  $self->helper(space_name => sub ($c, $s) { $s });
  $self->helper(tidy => sub ($c, $s) {
    $s =~ s/<\s*\/?\s*script[^>]*>?//gi;
    $s =~ s/alert//gi;
    return $s;
  });
  $self->helper(paragraphs => sub ($c, $text) {
    return Mojo::ByteStream->new(join '', map { '<p>' . (xml_escape($_) =~ s/\n/<br>/gr) . '</p>' } split /\n\n+/, $text);
  });
  $self->helper(basket_count => sub ($c) { scalar @{$c->visit->{basket} // []} });
  $self->helper(tonight => sub ($c) {
    return $c->stash->{'house.next'} //= db()->selectrow_hashref(
      'SELECT p.id, p.starts, p.space, s.title FROM performances p JOIN shows s ON s.id = p.show_id WHERE p.starts > ? ORDER BY p.starts LIMIT 1',
      undef, stamp()) // {};
  });

  # sign-in codes, RFC 6238
  $self->helper(code_for => sub ($c, $key, $step = 0) {
    my %v; @v{'A' .. 'Z', 2 .. 7} = 0 .. 31;
    my $bits = join '', map { sprintf '%05b', $v{$_} } split //, $key;
    my $raw = pack 'B*', substr $bits, 0, 8 * int(length($bits) / 8);
    my $mac = hmac_sha1(pack('Q>', int(time / 30) + $step), $raw);
    my $o   = ord(substr $mac, -1) & 15;
    return sprintf '%06d', (unpack('N', substr $mac, $o, 4) & 0x7fffffff) % 1_000_000;
  });
  $self->helper(code_ok => sub ($c, $key, $given) {
    $given =~ s/\s//g;
    return !!grep { $c->code_for($key, $_) eq $given } -1, 0, 1;
  });
}

1;
