package Playhouse::Store;
use Mojo::Base -strict, -signatures;
use DBI;
use POSIX qw(strftime);
use Mojo::File qw(path);
use Exporter 'import';
our @EXPORT_OK = qw(db reader seats_for hash_password check_password stamp letter record create);

my ($dbh, $ro, $pid) = (undef, undef, 0);
my $file = $ENV{PLAYHOUSE_DB} || '/srv/data/playhouse.db';

sub _open (%extra) {
  my $h = DBI->connect("dbi:SQLite:dbname=$file", '', '',
    {RaiseError => 1, PrintError => 0, AutoCommit => 1, sqlite_unicode => 1, %extra});
  $h->do('PRAGMA busy_timeout = 6000');
  return $h;
}

sub _fresh () {
  return if $pid == $$;
  ($dbh, $ro, $pid) = (undef, undef, $$);
}

sub db ()     { _fresh(); return $dbh //= _open() }
sub reader () { _fresh(); return $ro  //= do { my $h = _open(); $h->do('PRAGMA query_only = 1'); $h } }

sub stamp ($offset = 0) { return strftime('%Y-%m-%d %H:%M', localtime(time + $offset)) }

my @chars = ('a' .. 'z', 'A' .. 'Z', 0 .. 9, '.', '/');
sub hash_password ($plain) {
  utf8::encode($plain);
  return crypt($plain, $chars[rand @chars] . $chars[rand @chars]);
}
sub check_password ($plain, $hash) {
  utf8::encode($plain);
  return length($plain) && (crypt($plain, $hash) // '') eq $hash;
}

sub letter ($email, $subject, $body) {
  db()->do('INSERT INTO letters (email, sent, subject, body) VALUES (?,?,?,?)', undef, $email, stamp(), $subject, $body);
}
sub record ($kind, $text) {
  db()->do('INSERT INTO house_log (at, kind, entry) VALUES (?,?,?)', undef, strftime('%Y-%m-%d %H:%M:%S', localtime), $kind, $text);
}

my %HOUSE = (
  'Main House' => [map { [$_->[0], $_->[1], $_->[2]] }
      ['A', 12, 3400], ['B', 13, 3400], ['C', 14, 3400], ['D', 15, 2800], ['E', 16, 2800], ['F', 16, 2800],
      ['G', 17, 2800], ['H', 18, 2800], ['J', 18, 1900], ['K', 19, 1900], ['L', 20, 1900]],
  'Studio' => [map { [$_, 9, 1600] } 'A' .. 'F'],
);
sub seats_for ($space) {
  my @out;
  for my $row (@{$HOUSE{$space} // []}) {
    push @out, {seat => "$row->[0]$_", row => $row->[0], number => $_, price => $row->[2]} for 1 .. $row->[1];
  }
  return \@out;
}

sub create () {
  return if -s $file;
  my $h = _open();
  $h->do('PRAGMA journal_mode = WAL');
  $h->do($_) for grep {/\S/} split /;\s*\n/, <<'SQL';
CREATE TABLE patrons (id INTEGER PRIMARY KEY, email TEXT UNIQUE NOT NULL, name TEXT NOT NULL, password TEXT NOT NULL,
  role TEXT NOT NULL DEFAULT 'patron', phone TEXT DEFAULT '', town TEXT DEFAULT '', news INTEGER DEFAULT 0,
  reminders INTEGER DEFAULT 1, two_step INTEGER DEFAULT 0, two_step_key TEXT DEFAULT '', joined TEXT);
CREATE TABLE shows (id INTEGER PRIMARY KEY, slug TEXT UNIQUE, title TEXT, genre TEXT, author TEXT, director TEXT, tagline TEXT,
  synopsis TEXT, running TEXT, guidance TEXT, ink TEXT, tint TEXT, cast_list TEXT, press TEXT);
CREATE TABLE performances (id INTEGER PRIMARY KEY, show_id INTEGER, space TEXT, starts TEXT, access TEXT DEFAULT '', price_from INTEGER, on_sale INTEGER DEFAULT 1);
CREATE TABLE orders (id INTEGER PRIMARY KEY, ref TEXT UNIQUE, patron_id INTEGER, name TEXT, status TEXT, total INTEGER, discount TEXT DEFAULT '', placed TEXT, seats TEXT);
CREATE TABLE tickets (id INTEGER PRIMARY KEY, order_ref TEXT, performance_id INTEGER, seat TEXT, patron_id INTEGER, holder TEXT, price INTEGER, UNIQUE (performance_id, seat));
CREATE TABLE plaques (id INTEGER PRIMARY KEY, seat TEXT UNIQUE, dedication TEXT, patron_id INTEGER, added TEXT);
CREATE TABLE friends (card TEXT PRIMARY KEY, name TEXT, level TEXT, renews TEXT);
CREATE TABLE offers (code TEXT PRIMARY KEY, percent INTEGER, max_seats INTEGER, note TEXT);
CREATE TABLE letters (id INTEGER PRIMARY KEY, email TEXT, sent TEXT, subject TEXT, body TEXT);
CREATE TABLE resets (token TEXT PRIMARY KEY, patron_id INTEGER, made INTEGER);
CREATE TABLE attempts (address TEXT, at INTEGER);
CREATE TABLE visits (id TEXT PRIMARY KEY, data TEXT, seen INTEGER);
CREATE TABLE house_log (id INTEGER PRIMARY KEY, at TEXT, kind TEXT, entry TEXT);
CREATE TABLE messages (id INTEGER PRIMARY KEY, at TEXT, name TEXT, email TEXT, topic TEXT, body TEXT);
CREATE INDEX t_perf ON tickets (performance_id);
CREATE INDEX t_patron ON tickets (patron_id);
CREATE INDEX a_addr ON attempts (address, at)
SQL
  $h->begin_work;
  _seed($h);
  $h->commit;
  $h->disconnect;
}

sub _seed ($h) {
  srand 1931;
  my $day = sub ($d, $t) { return strftime('%Y-%m-%d', localtime(time + $d * 86400)) . " $t" };
  my $ins = sub ($table, @v) { $h->do("INSERT INTO $table VALUES (" . join(',', ('?') x @v) . ')', undef, @v) };

  my @people = (
    # name, email, password, role, phone, town, news, reminders, two step, key
    ['Beatrix Lorne', 'beatrix.lorne@larkspurplayhouse.example', 'Overture-Bassoon-58', 'manager', '01632 960 104', 'Wexcombe', 0, 1, 1, 'KR4WY5DFNRQXGZLSMVXGIZJT'],
    ['Jonah Pike', 'jonah.pike@larkspurplayhouse.example', 'Fly-Floor-Rigging-3', 'crew', '01632 960 118', 'Wexcombe', 0, 1, 0, ''],
    ['Saskia Dunmore', 'saskia.dunmore@larkspurplayhouse.example', 'Greasepaint&Glue9', 'crew', '01632 960 121', 'Hatherley', 0, 1, 0, ''],
    ['Kofi Mensah', 'kofi.mensah@larkspurplayhouse.example', 'Lantern-Gel-L201', 'crew', '01632 960 125', 'Wexcombe', 0, 1, 0, ''],
    ['Nell Ashby', 'nell.ashby@mail.example', 'Velvet-Row-Seven', 'patron', '07700 900 214', 'Hatherley', 1, 1, 0, ''],
    ['Harriet Quill', 'harriet.quill@mail.example', 'Marginalia&Ink4', 'patron', '07700 900 377', 'Wexcombe', 1, 1, 0, ''],
    ['Owen Tadley', 'owen.tadley@mail.example', 'butterfly', 'patron', '07700 900 402', 'Marlow Green', 0, 1, 0, ''],
    ['Priyanka Voss', 'priyanka.voss@mail.example', 'Tarragon!Lane22', 'patron', '07700 900 459', 'Wexcombe', 1, 1, 0, ''],
    ['Desmond Achterberg', 'd.achterberg@mail.example', 'chocolate1', 'patron', '07700 900 518', 'Hatherley', 0, 0, 0, ''],
    ['Lucia Fennimore', 'lucia.fennimore@mail.example', 'Pomegranate-81x', 'patron', '07700 900 533', 'Stoke Verity', 1, 1, 0, ''],
    ['Tobias Renn', 'tobias.renn@mail.example', 'Q7-hedgerow-Q7', 'patron', '07700 900 590', 'Wexcombe', 0, 1, 0, ''],
    ['Agnes Holloway', 'agnes.holloway@mail.example', 'rainbow1', 'patron', '07700 900 616', 'Marlow Green', 1, 1, 0, ''],
    ['Marcus Eddowes', 'marcus.eddowes@mail.example', 'Slate+Copper+9', 'patron', '07700 900 648', 'Hatherley', 0, 1, 0, ''],
    ['Yasmin Corrigan', 'yasmin.corrigan@mail.example', 'Heliotrope.55', 'patron', '07700 900 702', 'Wexcombe', 1, 1, 0, ''],
    ['Fergus Abelard', 'fergus.abelard@mail.example', 'Cobblestone_77', 'patron', '07700 900 771', 'Stoke Verity', 0, 1, 0, ''],
  );
  my $id = 0;
  for my $p (@people) {
    $ins->('patrons', ++$id, $p->[1], $p->[0], hash_password($p->[2]), @$p[3 .. 9], strftime('%Y-%m-%d', localtime(time - 86400 * (900 - $id * 41))));
  }

  my @shows = (
    ['the-hollow-hill', 'The Hollow Hill', 'drama', 'Rosalind Teague', 'Beatrix Lorne', 'Some doors only open from the inside.',
      "Every autumn the village of Carrow walks to the hill with lamps and walks home again without speaking. This year Ada Merrow has come back after eleven years away, and she has questions.\n\nRosalind Teague's new play is a family story told in the shape of a ghost story: funny, sharp and very hard to shake off on the way home.",
      '2 hours 20 minutes, with an interval', 'Ages 12 and over. Haze, a blackout and one loud door.', '#4338a8', '#e6e3fa',
      "Ada Merrow|Ines Calloway\nTobiah Merrow|Graham Oyelaran\nMrs Fenn|Patience Willoughby\nThe Lamplighter|Rafe Dunnock", 'A hush fell over the stalls and stayed there.|The Wexcombe Courier'],
    ['mrs-pym-takes-the-stairs', 'Mrs Pym Takes the Stairs', 'comedy', 'Dilys Overbury', 'Hal Whitcombe', 'Nine floors. Four secrets. No lift.',
      "The lift at Alma Court is broken again, so Mrs Pym is walking up to the ninth floor with a birthday cake. She will meet everyone she has ever annoyed.\n\nA one-act farce for four actors, eleven doors and one increasingly battered sponge.",
      '80 minutes, no interval', 'Ages 8 and over. Contains cake.', '#b02442', '#ffe3e7',
      "Mrs Pym|Honor Blythe\nMr Aldous, and others|Tunde Marsh\nBernadette|Kit Salloway\nThe Landlord|Piers Montrose", 'I laughed so much I missed my bus.|Hatherley Echo'],
    ['semaphore', 'Semaphore', 'musical', 'Jude Marchetti and Oona Blake', 'Femi Adair', 'Say it with your whole arms.',
      "1929. Two signal operators on facing hilltops fall in love one letter at a time, while the telephone company lays its cable through the valley between them.\n\nA big-hearted new musical with a live band of nine and a finale that uses the whole building.",
      '2 hours 30 minutes, with an interval', 'Ages 7 and over. Flashing lights in Act Two.', '#0f5c63', '#dcf0ef',
      "Wren|Safiya Lund\nEmrys|Callum Dray\nThe Telephone Man|Bartholomew Finch\nPostmistress|Odette Grange", 'The tunes follow you down the hill.|Stage & Circle'],
    ['the-clockmakers-apprentice', "The Clockmaker's Apprentice", 'family', 'Tamar Eldridge', 'Saskia Dunmore', 'What would you do with one more hour?',
      "Pip can mend anything except the great clock of Tockwell, which has stopped at four minutes to bedtime. Puppets, trap doors and a very grumpy cuckoo.\n\nMade for families, with a relaxed performance every Sunday.",
      '65 minutes, no interval', 'Ages 4 and over. Relaxed performances on Sundays.', '#173f35', '#dcece6',
      "Pip|Lottie Amadi\nMaster Tock|Ned Fairweather\nCuckoo|Bea Longstaff", 'My six year old asked to go again before the bows.|A parent, preview week'],
    ['nine-lanterns', 'Nine Lanterns', 'dance', 'Mei-Lin Hartog', 'Mei-Lin Hartog', 'A dance for the longest night.',
      "Nine dancers, nine lanterns, one long night. Choreographer Mei-Lin Hartog returns to the Studio with a piece about waiting up for people you love.\n\nPerformed in the round with live strings.",
      '55 minutes, no interval', 'All ages. Low light throughout.', '#581c4f', '#f6e2ee',
      "Dancers|The Hartog Company\nViolin|Anselm Brody\nCello|Ruth Okonjo", 'Nobody wanted to be the first to clap.|Movement Quarterly'],
    ['a-winter-ledger', 'A Winter Ledger', 'drama', 'Edmund Sayle', 'Hal Whitcombe', 'Every debt is written down somewhere.',
      "In a snowed-in counting house, three siblings divide what their father left behind. Then the fourth name turns up in the books.\n\nEdmund Sayle's 1951 thriller in its first staging here since the opening run.",
      '2 hours 10 minutes, with an interval', 'Ages 12 and over.', '#20435f', '#e1ebf3',
      "Constance|Philippa Rowe\nArthur|Dev Anand Shaw\nMartin|Jools Hendry\nThe Clerk|Sylvester Crane", 'A slow freeze, beautifully done.|The Wexcombe Courier'],
    ['moth-club', 'Moth Club', 'cabaret', 'Various artists', 'Kofi Mensah', 'Late, loud and drawn to the light.',
      "Our Friday late show. Six acts, one host and a bar that stays open. Expect torch songs, bad magic, good magic and somebody's first five minutes.\n\nThe line-up changes every week.",
      '90 minutes, with a bar break', 'Ages 18 and over.', '#6f7d12', '#f1f6d3',
      "Host|Madame Lumen\nAnd|five different acts each week", 'Gloriously unhinged.|Late Edition'],
    ['twelfth-night', 'Twelfth Night', 'classic', 'William Shakespeare', 'Femi Adair', 'Nothing that is so, is so.',
      "Shipwrecks, yellow stockings and the best bad party in theatre. Our spring Shakespeare moves Illyria to a seaside hotel at the end of the season.\n\nWith original songs by Jude Marchetti.",
      '2 hours 35 minutes, with an interval', 'Ages 10 and over.', '#1c5fb8', '#e0ecfa',
      "Viola|Safiya Lund\nOlivia|Ines Calloway\nMalvolio|Graham Oyelaran\nFeste|Kit Salloway", 'Previews in the spring.|Larkspur Playhouse'],
  );
  $id = 0;
  $ins->('shows', ++$id, @$_) for @shows;

  my (@perf, $wday);
  my $dow = sub ($d) { return (localtime(time + $d * 86400))[6] };
  for my $d (0 .. 74) {
    my $w = $dow->($d);
    if    ($d <= 16)             { push @perf, [1, 'Main House', $d, '19:30', $w == 3 ? 'Captioned' : ''] if $w >= 2 || $d == 0; push @perf, [1, 'Main House', $d, '14:30', 'Audio described'] if $w == 6 }
    elsif ($d >= 21 && $d <= 45) { push @perf, [3, 'Main House', $d, '19:30', $w == 4 ? 'BSL interpreted' : ''] if $w >= 3; push @perf, [3, 'Main House', $d, '14:30', ''] if $w == 6 }
    elsif ($d >= 50 && $d <= 60) { push @perf, [6, 'Main House', $d, '19:30', ''] if $w >= 3 }
    elsif ($d >= 63)             { push @perf, [8, 'Main House', $d, '19:30', $w == 3 ? 'Captioned' : ''] if $w >= 3 }
    push @perf, [7, 'Studio', $d, '22:15', ''] if $w == 5 && $d < 60;
    push @perf, [4, 'Studio', $d, '11:00', $w == 0 ? 'Relaxed' : ''] if ($w == 0 || $w == 6) && $d < 48;
    push @perf, [2, 'Studio', $d, '19:45', ''] if $w >= 2 && $w <= 4 && $d < 26;
    push @perf, [5, 'Studio', $d, '20:00', ''] if $w >= 2 && $w <= 4 && $d >= 30 && $d < 46;
  }
  my %from = ('Main House' => 1900, 'Studio' => 1600);
  $id = 200;
  my (@made);
  for my $p (@perf) {
    $ins->('performances', ++$id, $p->[0], $p->[1], $day->($p->[2], $p->[3]), $p->[4], $from{$p->[1]}, 1);
    push @made, [$id, @$p];
  }

  my ($order, $ticket) = (20410, 10400);
  my @crowd = (6 .. 15);
  my $sell = sub ($perf, $who, $seats) {
    $order += 1 + int rand 3;
    my %price = map { $_->{seat} => $_->{price} } @{seats_for($perf->[2])};
    my ($total, $name) = (0, $people[$who - 1][0]);
    for my $s (@$seats) {
      $ins->('tickets', ++$ticket, "LP-$order", $perf->[0], $s, $who, $name, $price{$s});
      $total += $price{$s};
    }
    $ins->('orders', undef, "LP-$order", $who, $name, 'paid', $total, '', strftime('%Y-%m-%d %H:%M', localtime(time - int(rand 20 * 86400))), join(' ', @$seats));
  };
  my ($first) = grep { $_->[1] == 1 && $_->[3] >= 2 } @made;
  my ($later) = grep { $_->[1] == 3 } @made;
  my ($pym)   = grep { $_->[1] == 2 } @made;
  $sell->($first, 6, ['C7', 'C8']);
  $sell->($first, 5, ['F9']);
  $sell->($later, 12, ['A5', 'A6']);
  $sell->($later, 5, ['E4', 'E5']);
  for my $p (@made) {
    my %gone = map { $_->[0] => 1 } @{$h->selectall_arrayref('SELECT seat FROM tickets WHERE performance_id = ?', undef, $p->[0])};
    my $fill = $p->[3] < 10 ? .55 : $p->[3] < 30 ? .34 : .14;
    my @all = map { $_->{seat} } @{seats_for($p->[2])};
    for (my $i = 0; $i < @all;) {
      my $n = 1 + int rand 4;
      if (rand() < $fill) {
        my @s = grep { !$gone{$_} } grep {defined} @all[$i .. $i + $n - 1];
        my $row = $s[0] ? substr($s[0], 0, 1) : '';
        @s = grep { substr($_, 0, 1) eq $row } @s;
        $sell->($p, $crowd[rand @crowd], \@s) if @s;
      }
      $i += $n;
    }
  }

  $id = 0;
  $ins->('plaques', ++$id, @$_, $day->(-200 + $id * 14, '10:00')) for (
    ['A6', 'For Walter, who always sat up straight', 6], ['C3', 'Owen & Mae, first date, 1988', 7], ['D8', 'In memory of Nan Holloway, usher for 31 years', 12],
    ['E12', 'To whoever is sitting here: enjoy it', 8], ['F2', 'The Tuesday Knitting Circle', 10], ['G9', 'Best seat in the house. Do not tell anyone.', 13],
    ['H5', 'Reserved for the ghost', 11], ['K10', 'From the Youth Company of 1985', 14]);

  $ins->('friends', @$_) for (['LF-204417', 'Harriet Quill', 'Supporter', $day->(190, '')], ['LF-204452', 'Priyanka Voss', 'Friend', $day->(80, '')], ['LF-204519', 'Agnes Holloway', 'Benefactor', $day->(300, '')], ['LF-204588', 'Lucia Fennimore', 'Friend', $day->(35, '')]);
  $ins->('offers', @$_) for (['MATINEE10', 10, 6, 'Ten per cent off'], ['PRESSNIGHT', 100, 2, 'Press allocation']);

  my $l = sub ($e, $d, $s, $b) { $ins->('letters', undef, $e, $day->($d, '09:12'), $s, $b) };
  $l->('nell.ashby@mail.example', -40, 'Welcome to the Playhouse', "Dear Nell,\n\nYour account is ready. We keep a copy of everything we send you here, in case it goes astray.\n\nThe Box Office");
  $l->('nell.ashby@mail.example', -6, 'Your tickets for The Hollow Hill', "Dear Nell,\n\nSeat F9 is yours. Doors open 45 minutes before the show. The bar takes interval orders.\n\nThe Box Office");
  $l->('nell.ashby@mail.example', -3, 'Your tickets for Semaphore', "Dear Nell,\n\nSeats E4 and E5 are booked. If your plans change you can send a ticket to somebody else from your account.\n\nThe Box Office");

  my $g = sub ($d, $t, $k, $e) { $ins->('house_log', undef, $day->($d, $t), $k, $e) };
  $g->(-4, '17:02:11', 'house',   'Main House opened. Iron tested, up and down, 28 seconds.');
  $g->(-4, '17:20:45', 'sign-in', 'Welcome jonah.pike@larkspurplayhouse.example');
  $g->(-4, '18:41:09', 'sales',   'Door sales opened. Float counted.');
  $g->(-3, '09:58:30', 'sign-in', 'Welcome saskia.dunmore@larkspurplayhouse.example');
  $g->(-3, '11:16:02', 'sign-in', 'Refused priyanka.vos@mail.example');
  $g->(-3, '11:16:20', 'sign-in', 'Welcome priyanka.voss@mail.example');
  $g->(-3, '16:33:51', 'house',   'Seat J14 out of use, arm loose. Reported to workshop.');
  $g->(-2, '08:47:12', 'sign-in', 'Refused Overture-Bassoon-58');
  $g->(-2, '08:47:31', 'sign-in', 'Welcome beatrix.lorne@larkspurplayhouse.example');
  $g->(-2, '10:05:44', 'house',   'Fire doors checked, all clear.');
  $g->(-2, '14:12:08', 'sign-in', 'Refused marcus.eddowes@mail.example');
  $g->(-2, '14:12:39', 'sign-in', 'Welcome marcus.eddowes@mail.example');
  $g->(-1, '12:01:27', 'post',    'Letter to agnes.holloway@mail.example: Your tickets for Semaphore');
  $g->(-1, '18:55:03', 'house',   'Interval bell late by a minute. Clock reset.');
  $g->(-1, '19:22:48', 'sign-in', 'Welcome kofi.mensah@larkspurplayhouse.example');

  my $m = sub ($d, @v) { $ins->('messages', undef, $day->($d, '13:20'), @v) };
  $m->(-5, 'Lucia Fennimore', 'lucia.fennimore@mail.example', 'Access', 'Hello, is there step-free access from the car park to the Studio?');
  $m->(-2, 'Marcus Eddowes', 'marcus.eddowes@mail.example', 'Group booking', 'We are a group of 22 from Hatherley College and would like the Thursday of Semaphore if you have a block together.');
}

1;
