$(function () {
  'use strict';
  var clean = function (s) { return $('<i>').text(s == null ? '' : s).html(); };
  var pounds = function (p) { return '\u00a3' + (p / 100).toFixed(2).replace(/\.00$/, ''); };
  var days = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  var months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  var parts = function (at) {
    var m = /^(\d+)-(\d+)-(\d+) (\d+):(\d+)/.exec(at), h = +m[4];
    return { day: +m[3], dow: days[new Date(+m[1], m[2] - 1, +m[3]).getDay()], mon: months[m[2] - 1].substr(0, 3), month: months[m[2] - 1] + ' ' + m[1], clock: (h % 12 || 12) + '.' + m[5] + (h < 12 ? 'am' : 'pm') };
  };

  $('.menu').on('click', function () {
    var open = $('#nav').toggleClass('open').hasClass('open');
    $(this).attr('aria-expanded', open);
  });

  /* what's on */
  var $bill = $('#listing');
  if ($bill.length) {
    var filter = {};
    var draw = function () {
      $bill.attr('aria-busy', 'true');
      $.getJSON('/api/performances', filter).done(function (data) {
        var html = '', last = '';
        $.each(data.performances, function (i, p) {
          var d = parts(p.starts);
          if (d.month !== last) { html += '<h2 class="month">' + d.month + '</h2>'; last = d.month; }
          html += '<a href="/performances/' + p.id + '" class="g-' + clean(p.slug) + '"><span class="date"><span>' + d.dow + '</span><b>' + d.day + '</b><span>' + d.mon + '</span></span><span><h3>' + clean(p.title) + '</h3><span class="meta">' + d.clock + ', ' + clean(p.space) + '</span></span><span class="left">from ' + pounds(p.price_from) + '</span><span class="go">Choose seats</span></a>';
        });
        $bill.html(html || '<div class="empty"><h3>Nothing on with those choices</h3><p>Try another kind of show or the other stage.</p></div>');
        $('#count').text(data.performances.length + (data.performances.length === 1 ? ' performance' : ' performances'));
      }).fail(function () {
        $bill.html('<div class="empty"><h3>The listing did not load</h3><p>Please refresh the page.</p></div>');
      }).always(function () { $bill.removeAttr('aria-busy'); });
    };
    $('.pills button').on('click', function () {
      var $b = $(this);
      $b.addClass('on').attr('aria-pressed', 'true').siblings().removeClass('on').attr('aria-pressed', 'false');
      if ($b.data('value')) { filter[$b.data('filter')] = $b.data('value'); } else { delete filter[$b.data('filter')]; }
      draw();
    });
  }

  /* seat plan */
  var $plan = $('#plan');
  if ($plan.length) {
    var picked = {}, $tip = $('<div class="tip" role="status" hidden>').appendTo('body');
    var totals = function () {
      var list = '', sum = 0, names = [];
      $.each(picked, function (seat, price) { names.push(seat); sum += price; list += '<li><span>Seat ' + clean(seat) + '</span><span>' + pounds(price) + '</span></li>'; });
      $('#picked').html(list || '<li><span class="quiet">No seats chosen yet</span></li>');
      $('#sum').text(pounds(sum));
      $('#seats').val(names.join(','));
      $('#book').prop('disabled', !names.length);
    };
    var show = function () {
      var $s = $(this), s = $s.data('seat'), at = $s.offset();
      var html = '<b>Seat ' + s.seat + '</b>, ' + (s.sold ? 'sold' : pounds(s.price));
      if (s.plaque) { html += '<em>' + s.plaque + '</em>'; }
      $tip.html(html).prop('hidden', false);
      var left = Math.min(Math.max(8, at.left - 60), $(window).width() - $tip.outerWidth() - 8);
      $tip.css({ left: left, top: at.top - $tip.outerHeight() - 10 });
    };
    $.getJSON('/api/performances/' + $plan.data('performance') + '/seats').done(function (data) {
      var rows = {}, order = [], top = 0;
      $.each(data.seats, function (i, s) { if (!rows[s.row]) { rows[s.row] = []; order.push(s.row); } rows[s.row].push(s); top = Math.max(top, s.price); });
      var prices = $.unique($.map(data.seats, function (s) { return s.price; }).slice()).sort(function (a, b) { return b - a; });
      prices = $.grep(prices, function (p, i) { return $.inArray(p, prices) === i; });
      var $rows = $('<div class="rows">');
      $.each(order, function (i, r) {
        var $r = $('<div class="row">').append('<i>' + r + '</i>'), mid = (rows[r].length - 1) / 2;
        $.each(rows[r], function (k, s) {
          var lift = -Math.round(Math.pow((k - mid) / 9, 2) * 20);
          $('<button type="button" class="seat">').text(s.number).data('seat', s)
            .addClass('band' + ($.inArray(s.price, prices) + 1)).toggleClass('sold', s.sold).toggleClass('named', !!s.plaque)
            .css('transform', 'translateY(' + lift + 'px)')
            .attr({ 'aria-pressed': 'false', 'aria-label': 'Row ' + r + ' seat ' + s.number + (s.sold ? ', sold' : ', ' + pounds(s.price)), 'aria-disabled': s.sold ? 'true' : null })
            .appendTo($r);
        });
        $r.append('<i>' + r + '</i>').appendTo($rows);
        $r.children('i').css('transform', 'translateY(' + -Math.round(Math.pow((mid + 1) / 9, 2) * 20) + 'px)');
      });
      $plan.find('.loading').remove();
      $plan.append($rows);
      $.each(prices, function (i, p) { $('<span>').css('--k', '').attr('style', '--k:' + ['#8c83ea', '#c0b9ff', '#eae7ff'][i] + ';').text(pounds(p)).insertBefore('#key-sold'); });
    }).fail(function () { $plan.find('.loading').text('The seat plan did not load. Please refresh the page.'); });
    $plan.on('mouseenter focusin', '.seat', show).on('mouseleave focusout', '.seat', function () { $tip.prop('hidden', true); });
    $plan.on('click', '.seat', function () {
      var $s = $(this), s = $s.data('seat');
      if (s.sold) { return; }
      if (picked[s.seat]) { delete picked[s.seat]; } else if ($.map(picked, function (v) { return v; }).length < 8) { picked[s.seat] = s.price; }
      $s.attr('aria-pressed', picked[s.seat] ? 'true' : 'false');
      totals();
    });
    totals();
  }

  /* archive */
  var $bills = $('#bills');
  if ($bills.length) {
    var card = Handlebars.compile($('#bill-card').html());
    $.ajax({ url: '/media/playbills/', dataType: 'json' }).done(function (files) {
      $bills.html($.map(files, function (f) {
        var m = /^(\d{4})-(.+)\.svg$/.exec(f.name);
        return m ? card({ file: f.name, year: m[1], title: m[2].replace(/-/g, ' ').replace(/\b[a-z]/g, function (c) { return c.toUpperCase(); }) }) : null;
      }).join(''));
    }).fail(function () { $bills.text('The archive did not load. Please refresh the page.'); });
  }

  /* service status */
  var $lamps = $('#lamps');
  if ($lamps.length) {
    $.getJSON('/api/status', { show: $lamps.data('show') }).done(function (data) {
      $lamps.find('.lamp').each(function () {
        var s = data[$(this).data('name')];
        if (s) { $(this).addClass(s.state).find('p').text(s.note); }
      });
    }).fail(function () { $lamps.find('p').text('No reading at the moment'); });
  }

  /* account */
  var send = function (url, body) { return $.ajax({ url: url, type: 'POST', contentType: 'application/json', data: JSON.stringify(body), dataType: 'json' }); };
  $('#preferences').on('change', 'input', function () {
    var body = {}; body[this.name] = this.checked;
    send('/api/patron/preferences', body).done(function () { $('#saved').text('Saved'); }).fail(function () { $('#saved').text('Not saved, please try again'); });
  });
  $('#two-step-off').on('click', function () {
    send('/api/patron/two-step', { on: false }).done(function () { location.reload(); }).fail(function () { $('#two-step-note').text('That did not work. Please try again.'); });
  });
});
