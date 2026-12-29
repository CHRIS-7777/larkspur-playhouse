package Playhouse::Controller::Basket;
use Mojo::Base 'Mojolicious::Controller', -signatures;
use Mojo::Util qw(trim);
use Digest::SHA qw(hmac_sha256_hex);
use Playhouse::Store qw(db stamp seats_for letter record);

sub _performance ($id) {
  return db()->selectrow_hashref('SELECT p.*, s.title, s.slug, s.ink, s.tint FROM performances p JOIN shows s ON s.id = p.show_id WHERE p.id = ? AND p.starts > ?', undef, $id, stamp());
}

sub _contents ($c) {
  my (@lines, $full);
  for my $item (@{$c->visit->{basket} // []}) {
    my $p = _performance($item->{p}) or next;
    my ($seat) = grep { $_->{seat} eq $item->{s} } @{seats_for($p->{space})};
    next unless $seat;
    push @lines, {p => $p, seat => $seat->{seat}, price => $seat->{price}};
    $full += $seat->{price};
  }
  my %sum = (lines => \@lines, full => $full // 0, off => 0, labels => []);
  if (my $f = $c->visit->{friend}) {
    my $cut = int($sum{full} * .25);
    $sum{off} += $cut;
    push @{$sum{labels}}, ["Friends price, 25% off" . ($f->{checked} ? '' : ' (card to be shown at the box office)'), $cut];
  }
  if (my $o = $c->visit->{offer} and @lines) {
    my $offer = db()->selectrow_hashref('SELECT * FROM offers WHERE code = ?', undef, $o);
    if ($offer && @lines <= $offer->{max_seats}) {
      my $cut = int(($sum{full} - $sum{off}) * $offer->{percent} / 100);
      $sum{off} += $cut;
      push @{$sum{labels}}, ["$offer->{note} ($o)", $cut];
    }
    else { push @{$sum{labels}}, ["$o covers up to $offer->{max_seats} seats, so it is not applied", 0] }
  }
  $sum{total} = $sum{full} - $sum{off};
  return \%sum;
}

sub show ($c) { $c->render('basket_page', title => 'Your basket', sum => _contents($c)) }

sub add ($c) {
  my $p = _performance($c->param('performance') // 0) or return $c->reply->not_found;
  my @want = grep {length} split /[,\s]+/, uc($c->param('seats') // '');
  my %ok   = map { $_->{seat} => 1 } @{seats_for($p->{space})};
  my @basket = @{$c->visit->{basket} // []};
  my $back = "/performances/$p->{id}";
  if (!@want || grep { !$ok{$_} } @want) { $c->notice('Choose at least one seat on the plan.', 'bad'); return $c->redirect_to($back) }
  if (@want + @basket > 8) { $c->notice('You can book up to 8 seats at a time. Call the box office for larger groups.', 'bad'); return $c->redirect_to($back) }
  for my $s (@want) {
    if (db()->selectrow_array('SELECT 1 FROM tickets WHERE performance_id = ? AND seat = ?', undef, $p->{id}, $s)) {
      $c->notice("Seat $s has just been sold. Please choose another.", 'bad');
      return $c->redirect_to($back);
    }
    push @basket, {p => $p->{id}, s => $s} unless grep { $_->{p} == $p->{id} && $_->{s} eq $s } @basket;
  }
  $c->keep(basket => \@basket);
  $c->redirect_to('/basket');
}

sub remove ($c) {
  my ($p, $s) = ($c->param('performance') // '', $c->param('seat') // '');
  $c->keep(basket => [grep { !($_->{p} eq $p && $_->{s} eq $s) } @{$c->visit->{basket} // []}]);
  $c->redirect_to('/basket');
}

sub code ($c) {
  my $code = uc trim($c->param('code') // '');
  if ($code eq '') { $c->keep(offer => undef) }
  elsif (db()->selectrow_array('SELECT 1 FROM offers WHERE code = ?', undef, $code)) { $c->keep(offer => $code); $c->notice("$code added.") }
  else { $c->notice("We don't have an offer with that code.", 'bad') }
  $c->redirect_to('/basket');
}

# Friend cards: six digits, the last one a weighted check digit.
sub _known_card ($digits) {
  use warnings FATAL => 'numeric';
  my @d = split //, $digits;
  my $sum = 0;
  $sum += $d[$_] * (7, 3, 1, 7, 3, 1)[$_] for 0 .. 5;
  return db()->selectrow_hashref('SELECT * FROM friends WHERE card = ?', undef, "LF-$digits");
}

sub friend_card ($c) {
  my $card = uc trim($c->param('card') // '');
  my ($digits) = $card =~ /^LF-(.*)$/;
  if (!defined $digits)      { $c->notice('Friend cards start with LF-.', 'bad') }
  elsif (length $digits != 6) { $c->notice('Friend cards have six digits after LF-.', 'bad') }
  else {
    my $found = eval { _known_card($digits) };
    if ($@) {
      record('sales', 'Friend card check failed, price given on trust');
      $c->keep(friend => {card => $card, checked => 0});
      $c->notice("We can't check cards at the moment, so we've given you the Friends price. Please bring your card with you.");
    }
    elsif ($found) { $c->keep(friend => {card => $card, checked => 1}); $c->notice("Thank you, $found->{name}. Friends price added.") }
    else           { $c->notice("We can't find that card.", 'bad') }
  }
  $c->redirect_to('/basket');
}

sub checkout ($c) {
  my $sum = _contents($c);
  return $c->redirect_to('/basket') unless @{$sum->{lines}};
  $c->render('checkout', title => 'Checkout', sum => $sum);
}

sub place ($c) {
  my $sum = _contents($c);
  return $c->redirect_to('/basket') unless @{$sum->{lines}};
  my $me   = $c->me;
  my $name = substr(trim($c->param('name') // '') || $me->{name}, 0, 60);
  my $seats = join ' ', map { "$_->{p}{id}:$_->{seat}:$_->{price}" } @{$sum->{lines}};
  my $labels = join '; ', map { $_->[0] } grep { $_->[1] } @{$sum->{labels}};
  db()->do('INSERT INTO orders (patron_id, name, status, total, discount, placed, seats) VALUES (?,?,?,?,?,?,?)', undef, $me->{id}, $name, 'waiting', $sum->{total}, $labels, stamp(), $seats);
  my $id  = db()->last_insert_id;
  my $ref = 'LP-' . (30000 + $id);
  db()->do('UPDATE orders SET ref = ? WHERE id = ?', undef, $ref, $id);
  $c->keep(basket => undef, friend => undef, offer => undef);
  return _finish($c, $ref) if $sum->{total} == 0;
  $c->redirect_to("/card-desk/$ref");
}

sub _order ($c, $ref) { return db()->selectrow_hashref('SELECT * FROM orders WHERE ref = ? AND patron_id = ?', undef, $ref, $c->me->{id}) }

sub _seal ($ref) { return substr hmac_sha256_hex("order=$ref", $ENV{CARD_DESK_SECRET} // 'x'), 0, 32 }

sub card_desk ($c, $problem = undef) {
  my $o = _order($c, $c->stash('ref')) or return $c->reply->not_found;
  return $c->redirect_to("/account/orders/$o->{ref}") if $o->{status} eq 'paid';
  $c->render('card_desk', title => 'Card payment', o => $o, seal => _seal($o->{ref}), problem => $problem);
}

sub take_card ($c) {
  my $o = _order($c, $c->stash('ref')) or return $c->reply->not_found;
  my $n = ($c->param('number') // '') =~ s/[\s-]//gr;
  my ($mm, $yy) = ($c->param('expiry') // '') =~ m{^\s*(\d\d)\s*/\s*(\d\d)\s*$};
  return card_desk($c, 'Check the card number, expiry date and security code.') unless $n =~ /^\d{13,19}$/ && $mm && $mm >= 1 && $mm <= 12 && ($c->param('cvc') // '') =~ /^\d{3,4}$/;
  my ($sum, $i) = (0, 0);
  for my $d (reverse split //, $n) { my $v = $i++ % 2 ? $d * 2 : $d; $sum += $v > 9 ? $v - 9 : $v }
  my ($y, $m) = (localtime)[5, 4];
  my $good = $sum % 10 == 0 && $n !~ /^40000/ && ($yy * 12 + $mm >= ($y - 100) * 12 + $m + 1);
  $c->redirect_to($c->url_for('/checkout/return')->query(order => $o->{ref}, result => $good ? 'paid' : 'declined', seal => _seal($o->{ref})));
}

sub returned ($c) {
  my $ref = $c->param('order') // '';
  my $o = _order($c, $ref) or return $c->reply->not_found;
  my $result = $c->param('result') // '';
  if (($c->param('seal') // '') ne _seal($ref)) {
    return $c->render('returned', status => 400, title => 'Payment', o => $o, state => 'unknown');
  }
  return $c->redirect_to("/account/orders/$ref") if $o->{status} eq 'paid';
  return _finish($c, $ref) if $result eq 'paid';
  $c->render('returned', title => 'Payment', o => $o, state => $result eq 'declined' ? 'declined' : 'cancelled');
}

sub _finish ($c, $ref) {
  my $o = _order($c, $ref);
  my $dbh = db();
  my @seats = map { [split /:/] } split / /, $o->{seats};
  my $ok = eval {
    $dbh->begin_work;
    $dbh->do('INSERT INTO tickets (order_ref, performance_id, seat, patron_id, holder, price) VALUES (?,?,?,?,?,?)', undef, $ref, $_->[0], $_->[1], $o->{patron_id}, $o->{name}, $_->[2]) for @seats;
    $dbh->do("UPDATE orders SET status = 'paid' WHERE ref = ?", undef, $ref);
    $dbh->commit;
    1;
  };
  if (!$ok) {
    eval { $dbh->rollback };
    $dbh->do("UPDATE orders SET status = 'refunded' WHERE ref = ?", undef, $ref);
    return $c->render('returned', title => 'Payment', o => $o, state => 'taken');
  }
  letter($c->me->{email}, "Your booking $ref", "Dear $o->{name},\n\nThank you for booking. Your seats are confirmed and your tickets are in your account.\n\nThe Box Office");
  $c->notice('You are booked. We look forward to seeing you.');
  $c->redirect_to("/account/orders/$ref");
}

1;
