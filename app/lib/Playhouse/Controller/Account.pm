package Playhouse::Controller::Account;
use Mojo::Base 'Mojolicious::Controller', -signatures;
use Mojo::Util qw(trim);
use Mojo::URL;
use Mojo::UserAgent;
use Playhouse::Store qw(db stamp hash_password check_password letter record);
use Playhouse::Fence;

my $TICKETS = 'SELECT t.*, p.starts, p.space, s.title, s.slug, s.ink, s.tint FROM tickets t JOIN performances p ON p.id = t.performance_id JOIN shows s ON s.id = p.show_id';

sub tickets ($c) {
  my $list = db()->selectall_arrayref("$TICKETS WHERE t.patron_id = ? ORDER BY p.starts, t.seat", {Slice => {}}, $c->me->{id});
  my $orders = db()->selectall_arrayref('SELECT * FROM orders WHERE patron_id = ? ORDER BY placed DESC, id DESC LIMIT 20', {Slice => {}}, $c->me->{id});
  $c->render('account/tickets', title => 'Your tickets', list => $list, orders => $orders);
}

sub send_ticket ($c) {
  my $t = db()->selectrow_hashref("$TICKETS WHERE t.id = ?", undef, $c->param('ticket') // 0);
  my $to = db()->selectrow_hashref('SELECT * FROM patrons WHERE email = ?', undef, lc trim($c->param('email') // ''));
  if (!$t)     { $c->notice("We can't find that ticket.", 'bad') }
  elsif (!$to) { $c->notice('That person needs a Playhouse account before you can send them a ticket.', 'bad') }
  else {
    db()->do('UPDATE tickets SET patron_id = ?, holder = ? WHERE id = ?', undef, $to->{id}, $to->{name}, $t->{id});
    letter($to->{email}, "A ticket for $t->{title}", "Dear $to->{name},\n\nTicket $t->{id} for $t->{title}, seat $t->{seat}, has been sent to you and is now in your account.\n\nThe Box Office");
    $c->notice("Ticket $t->{id} for $t->{title}, seat $t->{seat}, has moved from $t->{holder} to $to->{name}.");
  }
  $c->redirect_to('/account');
}

sub order ($c) {
  my $o = db()->selectrow_hashref('SELECT * FROM orders WHERE ref = ? AND patron_id = ?', undef, $c->stash('ref'), $c->me->{id}) or return $c->reply->not_found;
  my $list = db()->selectall_arrayref("$TICKETS WHERE t.order_ref = ? ORDER BY t.id", {Slice => {}}, $o->{ref});
  $c->render('account/order', title => "Order $o->{ref}", o => $o, list => $list);
}

sub letters ($c) {
  my $list = db()->selectall_arrayref('SELECT * FROM letters WHERE email = ? ORDER BY sent DESC, id DESC LIMIT 40', {Slice => {}}, $c->me->{email});
  $c->render('account/letters', title => 'Letters', list => $list);
}

sub details ($c) { $c->render('account/details', title => 'Your details', form => $c->me, problem => undef) }

sub save_details ($c) {
  my $me = $c->me;
  my %f = map { $_ => trim($c->param($_) // '') } qw(name email phone town);
  $f{email} = lc $f{email};
  my $bad = $f{name} eq '' ? 'Tell us your name.'
    : $f{email} !~ /^[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+$/ ? 'Enter a full email address.'
    : db()->selectrow_array('SELECT 1 FROM patrons WHERE email = ? AND id != ?', undef, $f{email}, $me->{id}) ? 'That address cannot be used.' : undef;
  return $c->render('account/details', status => 422, title => 'Your details', form => {%$me, %f}, problem => $bad) if $bad;
  my $company = $c->company;
  my $role = $me->{role} eq 'manager' ? 'manager' : $f{email} =~ /\@\Q$company\E$/ ? 'crew' : 'patron';
  db()->do('UPDATE patrons SET name = ?, email = ?, phone = ?, town = ?, role = ? WHERE id = ?', undef, (map { substr $_, 0, 80 } @f{qw(name email phone town)}), $role, $me->{id});
  $c->notice('Your details are saved.');
  $c->redirect_to('/account/details');
}

sub security ($c) {
  my $me = $c->me;
  my $key;
  if (!$me->{two_step}) {
    $key = $c->visit->{new_key};
    if (!$key) {
      open my $fh, '<:raw', '/dev/urandom' or die $!;
      read $fh, my $bytes, 24;
      $key = join '', map { ('A' .. 'Z', 2 .. 7)[ord($_) & 31] } split //, $bytes;
      $c->keep(new_key => $key);
    }
  }
  $c->render('account/security', title => 'Password and sign-in', key => $key);
}

sub password ($c) {
  my $me = $c->me;
  my $new = $c->param('new') // '';
  if    (!check_password($c->param('current') // '', $me->{password})) { $c->notice('Your current password is not right.', 'bad') }
  elsif (length $new < 10)                                              { $c->notice('Use at least 10 characters for your new password.', 'bad') }
  else { db()->do('UPDATE patrons SET password = ? WHERE id = ?', undef, hash_password($new), $me->{id}); $c->notice('Your password is changed.') }
  $c->redirect_to('/account/security');
}

sub two_step ($c) {
  my $key = $c->visit->{new_key};
  if ($key && $c->code_ok($key, $c->param('code') // '')) {
    db()->do('UPDATE patrons SET two_step = 1, two_step_key = ? WHERE id = ?', undef, $key, $c->me->{id});
    $c->keep(new_key => undef);
    $c->notice('Two-step sign-in is on. We will ask for a code next time.');
  }
  else { $c->notice('That code is not right. Check the time on your phone and try again.', 'bad') }
  $c->redirect_to('/account/security');
}

sub calendar ($c) { $c->render('account/calendar', title => 'Your calendar', address => '', problem => undef, reply => undef, events => undef) }

sub check_calendar ($c) {
  my $address = trim($c->param('address') // '');
  my %page = (title => 'Your calendar', address => $address, problem => undef, reply => undef, events => undef);
  my $url = Mojo::URL->new($address);
  my $host = $url->host // '';
  return $c->render('account/calendar', %page, status => 422, problem => 'Paste a full link, starting with http:// or https://.') unless ($url->scheme // '') =~ /^https?$/i && length $host;
  return $c->render('account/calendar', %page, status => 422, problem => 'Use the public link to your calendar.') if $host =~ /localhost|^127\.|::1\]?$/i;

  my $ua = Mojo::UserAgent->new(max_redirects => 0, connect_timeout => 3, request_timeout => 5, inactivity_timeout => 5, max_response_size => 262144, insecure => 1);
  my ($res, $hops) = (undef, 0);
  while ($hops++ < 4) {
    my $ok = Playhouse::Fence::reachable($url->host // '');
    my $tx = $ok ? $ua->get($url => {'User-Agent' => 'PlayhouseCalendar/1.2'}) : undef;
    $res = $tx && !($tx->error && !$tx->error->{code}) ? $tx->res : undef;
    last unless $res && $res->is_redirect && (my $to = $res->headers->location);
    $url = Mojo::URL->new($to)->to_abs($url);
  }
  return $c->render('account/calendar', %page, status => 502, problem => 'We could not reach that address.') unless $res;

  my $body = $res->text // '';
  my @events;
  while ($body =~ /BEGIN:VEVENT(.*?)END:VEVENT/sg) {
    my $e = $1;
    my ($start) = $e =~ /^DTSTART[^:\r\n]*:(\d{8}(?:T\d{4})?)/m or next;
    my ($title) = $e =~ /^SUMMARY[^:\r\n]*:([^\r\n]*)/m;
    $start =~ s/^(\d{4})(\d\d)(\d\d)(?:T(\d\d)(\d\d))?$/"$1-$2-$3" . (defined $4 ? " $4:$5" : '')/e;
    push @events, {starts => $start, title => $title // 'Busy'};
  }
  if (!@events && $body !~ /BEGIN:VCALENDAR/) {
    return $c->render('account/calendar', %page, problem => 'That address answered, but not with a calendar. This is what it sent:', reply => substr($body, 0, 4000));
  }
  my %mine;
  push @{$mine{substr $_->{starts}, 0, 10}}, $_ for @{db()->selectall_arrayref("$TICKETS WHERE t.patron_id = ? GROUP BY p.id", {Slice => {}}, $c->me->{id})};
  $_->{clash} = $mine{substr $_->{starts}, 0, 10} for @events;
  $c->render('account/calendar', %page, events => [sort { $a->{starts} cmp $b->{starts} } @events]);
}

1;
