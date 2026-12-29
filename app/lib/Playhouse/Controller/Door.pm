package Playhouse::Controller::Door;
use Mojo::Base 'Mojolicious::Controller', -signatures;
use Mojo::Util qw(trim);
use Playhouse::Store qw(db stamp hash_password check_password letter record);

sub _next ($c) {
  my $n = $c->param('next') // '';
  return $n =~ m{^/(?![/\\])[\w/\-.?=&%]*$} ? $n : '';
}

sub sign_in ($c) {
  return $c->redirect_to('/account') if $c->me;
  $c->render('sign_in', title => 'Sign in', next => _next($c), email => '', problem => undef);
}

sub check ($c) {
  my ($email, $password) = map { $c->param($_) // '' } qw(email password);
  my $again = sub ($text, $status) {
    $c->render('sign_in', status => $status, title => 'Sign in', next => _next($c), email => $email, problem => $text);
  };
  my $recent = db()->selectrow_array('SELECT COUNT(*) FROM attempts WHERE address = ? AND at > ?', undef, $email, time - 600);
  return $again->('Too many attempts for this address. Please wait ten minutes.', 429) if $recent >= 5;

  my $p = db()->selectrow_hashref('SELECT * FROM patrons WHERE email = ?', undef, lc trim $email);
  if (!$p || !check_password($password, $p->{password})) {
    db()->do('INSERT INTO attempts VALUES (?,?)', undef, $email, time);
    record('sign-in', "Refused $email");
    return $again->("We don't recognise that email and password.", 401);
  }
  db()->do('DELETE FROM attempts WHERE address = ?', undef, $email);

  $c->visit;
  $c->visit->{patron} = $p->{id};
  $p->{two_step} ? ($c->visit->{pending} = 1) : delete $c->visit->{pending};
  delete $c->visit->{tries};
  $c->basket_count ? $c->keep : $c->new_visit;    # someone halfway through booking keeps their seats

  if ($p->{two_step}) { return $c->redirect_to('/sign-in/code' . (_next($c) ? '?next=' . _next($c) : '')) }
  record('sign-in', "Welcome $p->{email}");
  $c->redirect_to(_next($c) || ($p->{role} eq 'patron' ? '/account' : '/stage-door'));
}

sub code ($c) {
  return $c->redirect_to('/sign-in') unless $c->holder && $c->visit->{pending};
  $c->render('sign_in_code', title => 'Your sign-in code', next => _next($c), problem => undef);
}

sub check_code ($c) {
  my $p = $c->holder;
  return $c->redirect_to('/sign-in') unless $p && $c->visit->{pending};
  if ($c->code_ok($p->{two_step_key}, $c->param('code') // '')) {
    $c->keep(pending => undef, tries => undef);
    record('sign-in', "Welcome $p->{email}");
    return $c->redirect_to(_next($c) || ($p->{role} eq 'patron' ? '/account' : '/stage-door'));
  }
  my $tries = ($c->visit->{tries} // 0) + 1;
  if ($tries >= 5) {
    $c->keep(patron => undef, pending => undef, tries => undef, notice => ['Too many wrong codes. Please sign in again.', 'bad']);
    return $c->redirect_to('/sign-in');
  }
  $c->keep(tries => $tries);
  $c->render('sign_in_code', status => 401, title => 'Your sign-in code', next => _next($c), problem => 'That code is not right. Codes change every 30 seconds.');
}

sub sign_out ($c) {
  if (my $id = $c->visit && $c->stash('visit.id')) { db()->do('DELETE FROM visits WHERE id = ?', undef, $id) }
  $c->res->headers->add('Set-Cookie' => 'lp_visit=; Path=/; Max-Age=0');
  $c->redirect_to('/');
}

sub join_us ($c) { $c->render('join', title => 'Create an account', form => {}, problem => undef) }

sub create ($c) {
  my %f = map { $_ => trim($c->param($_) // '') } qw(name email town);
  my $password = $c->param('password') // '';
  my $email = lc $f{email};
  my $company = $c->company;
  my $bad = $f{name} eq '' ? 'Tell us your name.'
    : $email !~ /^[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+$/ ? 'Enter a full email address.'
    : $email =~ /\@\Q$company\E$/ ? 'Playhouse addresses belong to the company and get stage door access. They are set up by the manager, not here.'
    : length $password < 10 ? 'Use at least 10 characters for your password.'
    : db()->selectrow_array('SELECT 1 FROM patrons WHERE email = ?', undef, $email) ? 'We could not create that account. Try signing in, or use another address.' : undef;
  return $c->render('join', status => 422, title => 'Create an account', form => \%f, problem => $bad) if $bad;
  db()->do('INSERT INTO patrons (email, name, password, town, joined) VALUES (?,?,?,?,?)', undef, $email, substr($f{name}, 0, 60), hash_password($password), substr($f{town}, 0, 60), substr(stamp(), 0, 10));
  my $id = db()->last_insert_id;
  letter($email, 'Welcome to the Playhouse', "Dear $f{name},\n\nYour account is ready. We keep a copy of everything we send you here, in case it goes astray.\n\nThe Box Office");
  $c->visit->{patron} = $id;
  $c->basket_count ? $c->keep : $c->new_visit;
  $c->redirect_to('/account');
}

sub forgotten ($c) { $c->render('forgotten', title => 'Forgotten password', sent => undef) }

sub send_link ($c) {
  my @given = map { lc trim $_ } @{$c->every_param('email')};
  return $c->render('forgotten', title => 'Forgotten password', sent => undef) unless @given && length $given[0];
  my $p = db()->selectrow_hashref("SELECT * FROM patrons WHERE email = ? AND role = 'patron'", undef, $given[0]);
  my $to = $given[-1];
  if ($p) {
    open my $fh, '<:raw', '/dev/urandom' or die $!;
    read $fh, my $bytes, 16;
    my $token = unpack 'H*', $bytes;
    db()->do('INSERT INTO resets VALUES (?,?,?)', undef, $token, $p->{id}, time);
    my $link = $c->url_for("/reset/$token")->to_abs;
    letter($to, 'Choose a new password', "Dear $p->{name},\n\nUse this link within an hour to choose a new password:\n$link\n\nIf you did not ask for this, you can ignore it.\n\nThe Box Office");
    record('post', "Letter to $to: Choose a new password /reset/$token");
  }
  $c->render('forgotten', title => 'Forgotten password', sent => $to);
}

sub _token ($c) {
  return db()->selectrow_hashref('SELECT p.*, r.token FROM resets r JOIN patrons p ON p.id = r.patron_id WHERE r.token = ? AND r.made > ?', undef, $c->stash('token'), time - 3600);
}

sub new_password ($c) {
  my $p = _token($c);
  $c->render('reset', status => $p ? 200 : 404, title => 'Choose a new password', p => $p, problem => undef);
}

sub save_reset ($c) {
  my $p = _token($c) or return $c->render('reset', status => 404, title => 'Choose a new password', p => undef, problem => undef);
  my $new = $c->param('password') // '';
  return $c->render('reset', status => 422, title => 'Choose a new password', p => $p, problem => 'Use at least 10 characters.') if length $new < 10;
  db()->do('UPDATE patrons SET password = ? WHERE id = ?', undef, hash_password($new), $p->{id});
  db()->do('DELETE FROM resets WHERE patron_id = ?', undef, $p->{id});
  $c->notice('Your new password is ready. Please sign in.');
  $c->redirect_to('/sign-in');
}

1;
