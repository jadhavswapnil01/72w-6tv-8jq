// lib/features/chat/crypto/mesh_body.dart
//
// The packed chat body inside the sealed Bluetooth envelope (spec §5.22): binary, compact and, where it pays,
// compressed, so a typical message travels in one Bluetooth packet. Bodies from older builds (JSON, first byte
// below 0x80) are still read by MeshChatBody.unpack.
//
//   [0] 0xC1  [1] flags  [2] kind  [3] origin
//   id, conversation, sender (compact ids)  createdAt (varint)
//   [name: text] [replyTo: id] [durationMs: varint] [waveform: text] [auth: varint n, n x (id, tag id)]
//   [body: varint length + bytes, DEFLATE with dictionary 1 when flagged]  audio: the rest
//
// Compact id: 0x00 text; 0x01 a lower-case UUID as 16 bytes; 0x10 + 2 x prefix (+1 for upper case) for
// prefix + even-length hex ("DTID-", "dm-", "grp-", "ack-" or none), as a length byte and the bytes.
import 'chat_trust.dart';
import 'dart:convert';
import 'dart:io' show ZLibDecoder, ZLibEncoder;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

import 'chat_crypto.dart' show MeshChatBody;

abstract final class MeshBody {
  static const magic = 0xC1;

  static const _deflated = 0x01;
  static const _name = 0x02;
  static const _reply = 0x04;
  static const _duration = 0x08;
  static const _waveform = 0x10;
  static const _auth = 0x20;
  static const _body = 0x40;
  static const _signed = 0x80; // certificate + signature (spec section 8); older apps refuse such a body

  /// Wire order is fixed: append only.
  static const _kinds = ['text', 'voice', 'ai', 'system', 'ack', 'typing'];
  static const _origins = ['mesh', 'local_ai', 'online'];

  static Uint8List encode(MeshChatBody b, [List<int> audio = const []]) {
    var flags = 0;
    Uint8List? text;
    if (b.body case final body?) {
      flags |= _body;
      final plain = utf8.encode(body);
      final packed = ChatCompress.deflate(plain);
      if (packed != null) flags |= _deflated;
      text = packed ?? plain;
    }
    final auth = b.auth;
    if (b.senderName != null) flags |= _name;
    if (b.replyTo != null) flags |= _reply;
    if (b.durationMs != null) flags |= _duration;
    if (b.waveform != null) flags |= _waveform;
    if (auth != null && auth.isNotEmpty) flags |= _auth;
    final cert = b.cert, sig = b.sig;
    if (cert != null && sig != null) flags |= _signed;
    final w = _Writer()
      ..byte(magic)
      ..byte(flags)
      ..label(b.kind, _kinds)
      ..label(b.origin, _origins)
      ..id(b.id)
      ..id(b.conversationId)
      ..id(b.senderId)
      ..varint(b.createdAt);
    if (b.senderName case final name?) w.text(name);
    if (b.replyTo case final reply?) w.id(reply);
    if (b.durationMs case final ms?) w.varint(ms);
    if (b.waveform case final wave?) w.text(wave);
    if (flags & _auth != 0) {
      w.varint(auth!.length);
      for (final e in auth.entries) {
        w
          ..id(e.key)
          ..id(e.value);
      }
    }
    if (flags & _signed != 0) {
      w
        ..bytes(cert!.x)
        ..bytes(cert.e)
        ..varint(cert.t)
        ..bytes(cert.s)
        ..bytes(sig!);
    }
    if (text != null) {
      w
        ..varint(text.length)
        ..bytes(text);
    }
    w.bytes(audio);
    return w.take();
  }

  /// Throws FormatException on anything malformed (the caller drops the envelope).
  static (MeshChatBody, Uint8List) decode(List<int> data) {
    final r = _Reader(data);
    if (r.byte() != magic) throw const FormatException('not a compact body');
    final flags = r.byte();
    final kind = r.label(_kinds);
    final origin = r.label(_origins);
    final id = r.id();
    final conversationId = r.id();
    final senderId = r.id();
    final createdAt = r.varint();
    final name = flags & _name != 0 ? r.text() : null;
    final reply = flags & _reply != 0 ? r.id() : null;
    final duration = flags & _duration != 0 ? r.varint() : null;
    final waveform = flags & _waveform != 0 ? r.text() : null;
    Map<String, String>? auth;
    if (flags & _auth != 0) {
      final n = r.varint();
      if (n > 1024) throw const FormatException('too many auth tags');
      auth = {for (var i = 0; i < n; i++) r.id(): r.id()};
    }
    ChatCert? cert;
    Uint8List? sig;
    if (flags & _signed != 0) {
      final x = Uint8List.fromList(r.bytes(32));
      final e = Uint8List.fromList(r.bytes(32));
      final t = r.varint();
      final s = Uint8List.fromList(r.bytes(64));
      sig = Uint8List.fromList(r.bytes(64));
      cert = ChatCert(uid: senderId, x: x, e: e, t: t, s: s);
    }
    String? body;
    if (flags & _body != 0) {
      final bytes = r.bytes(r.varint());
      body = utf8.decode(
        flags & _deflated != 0 ? ChatCompress.inflate(bytes) : bytes,
      );
    }
    return (
      MeshChatBody(
        id: id,
        conversationId: conversationId,
        senderId: senderId,
        senderName: name,
        kind: kind,
        body: body,
        createdAt: createdAt,
        replyTo: reply,
        durationMs: duration,
        waveform: waveform,
        auth: auth,
        origin: origin,
        cert: cert,
        sig: sig,
      ),
      r.rest(),
    );
  }
}

/// DEFLATE with preset dictionary 1 (spec §5.22). dart:io's raw mode ignores dictionaries, so this is zlib mode
/// with its fixed 6-byte header (it depends only on the dictionary) and 4-byte checksum taken off: AES-GCM already
/// guards integrity. A message is compressed only when that is smaller and decodes back on this phone.
abstract final class ChatCompress {
  /// Never change: phones decode with the same bytes. A new dictionary needs a new flag.
  static final Uint8List dictionary = utf8.encode(
    '${_dictionary1.join('\n')}\n',
  );

  static final List<int> _header = ZLibEncoder(
    level: 9,
    dictionary: dictionary,
  ).convert(const [0x20]).sublist(0, 6);

  /// At most this much text comes out of one body.
  static const maxPlain = 64 * 1024;

  /// The compressed form of [plain], or null when it would not be smaller (short or already dense input).
  static Uint8List? deflate(List<int> plain) {
    if (plain.length < 8) return null;
    try {
      final z = ZLibEncoder(level: 9, dictionary: dictionary).convert(plain);
      final packed = Uint8List.fromList(z.sublist(6, z.length - 4));
      if (packed.length >= plain.length) return null;
      return listEquals(inflate(packed), plain) ? packed : null;
    } on Object {
      return null;
    }
  }

  static Uint8List inflate(List<int> packed) {
    final out = _Capped(maxPlain);
    ZLibDecoder(dictionary: dictionary).startChunkedConversion(out)
      ..add(_header)
      ..add(packed)
      ..close();
    return out.take();
  }
}

class _Capped implements Sink<List<int>> {
  _Capped(this.limit);

  final int limit;
  final _out = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (_out.length + data.length > limit) {
      throw const FormatException('body too big');
    }
    _out.add(data);
  }

  @override
  void close() {}

  Uint8List take() => _out.takeBytes();
}

class _Writer {
  final _b = BytesBuilder(copy: false);

  void byte(int v) => _b.addByte(v);

  void bytes(List<int> v) => _b.add(v);

  void varint(int v) {
    if (v < 0) throw ArgumentError.value(v, 'varint', 'negative');
    while (v >= 0x80) {
      _b.addByte((v & 0x7F) | 0x80);
      v >>= 7;
    }
    _b.addByte(v);
  }

  void text(String s) {
    final u = utf8.encode(s);
    varint(u.length);
    bytes(u);
  }

  void label(String s, List<String> table) {
    final i = table.indexOf(s);
    if (i >= 0) return byte(i);
    byte(0xFF);
    text(s);
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _lower = RegExp(r'^[0-9a-f]+$');
  static final _upper = RegExp(r'^[0-9A-F]+$');

  void id(String s) {
    if (_uuid.hasMatch(s)) {
      byte(1);
      bytes(_hexBytes(s.replaceAll('-', '')));
      return;
    }
    for (var p = 0; p < _prefixes.length; p++) {
      if (!s.startsWith(_prefixes[p])) continue;
      final hex = s.substring(_prefixes[p].length);
      if (hex.isEmpty || hex.length.isOdd || hex.length > 510) continue;
      final lower = _lower.hasMatch(hex);
      if (!lower && !_upper.hasMatch(hex)) continue;
      byte(0x10 + p * 2 + (lower ? 0 : 1));
      byte(hex.length ~/ 2);
      bytes(_hexBytes(hex));
      return;
    }
    byte(0);
    text(s);
  }

  Uint8List take() => _b.takeBytes();
}

class _Reader {
  _Reader(this._d);

  final List<int> _d;
  var _at = 0;

  int byte() {
    if (_at >= _d.length) throw const FormatException('body cut short');
    return _d[_at++];
  }

  List<int> bytes(int n) {
    if (n < 0 || _at + n > _d.length) {
      throw const FormatException('body cut short');
    }
    return _d.sublist(_at, _at += n);
  }

  int varint() {
    var v = 0;
    for (var shift = 0; shift < 63; shift += 7) {
      final b = byte();
      v |= (b & 0x7F) << shift;
      if (b & 0x80 == 0) return v;
    }
    throw const FormatException('varint too long');
  }

  String text() => utf8.decode(bytes(varint()));

  String label(List<String> table) {
    final i = byte();
    if (i == 0xFF) return text();
    if (i >= table.length) throw const FormatException('unknown label');
    return table[i];
  }

  String id() {
    final code = byte();
    if (code == 0) return text();
    if (code == 1) {
      final h = _hex(bytes(16), upper: false);
      return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
    }
    final p = (code - 0x10) >> 1;
    if (code < 0x10 || p >= _prefixes.length) {
      throw const FormatException('unknown id');
    }
    return '${_prefixes[p]}${_hex(bytes(byte()), upper: code & 1 == 1)}';
  }

  Uint8List rest() => Uint8List.fromList(_d.sublist(_at));
}

const _prefixes = ['', 'DTID-', 'dm-', 'grp-', 'ack-'];

Uint8List _hexBytes(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

String _hex(List<int> b, {required bool upper}) {
  final s = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return upper ? s.toUpperCase() : s;
}

/// Dictionary 1: common chat words and phrases (Hindi, Hinglish, English; the most common last, where they cost
/// the fewest bits). Measured on chat lines it had never seen: 32 % smaller.
const _dictionary1 = [
  // Common emoji, written as code points (the source shows no emoji; the bytes are the same).
  "\u{263A}\u{FE0F}\u{1F642}\u{1F622}\u{1F621}\u{1F914}\u{1F60E}\u{1F970}\u{1F618}\u{1F64C}\u{1F44F}\u{1F4AF}\u{2728}\u{1F389}\u{2764}\u{FE0F}\u{1F44D}\u{1F64F}\u{1F60A}\u{1F60D}\u{1F525}\u{2705}\u{1F44C}\u{1F62D}\u{1F923}\u{1F605}\u{1F602}",
  r"अलार्म लगा लो। चिंता मत करो। सब ठीक है। जल्दी उठना है। कल सुबह। आज रात। अभी आ रहा हूँ। मैं ठीक हूँ। आप कहाँ हैं? तुम कहाँ हो? क्या हुआ? हम आ रहे हैं। जल्दी आओ। होटल पहुँच गया। कोई बात नहीं। धन्यवाद। ठीक है। हाँ नहीं कहाँ क्यों कैसे कब कौन क्या है हैं था थी थे हो गया हो गई को से में पर और भी अभी कल आज मैं हम तुम आप वो यह वह मेरा मेरी तुम्हारा हमारा उनका",
  r"switch off, charger, kiske paas, kiska, kisko, mera phone, mera, meri, tera, teri, tumhara, hamara, unka, sundar hai, bahut, bohot, thoda, zyada, jagah, photo bhejo, bhejo, bhej do, dekho, suno, bolo, batao, bata do, pata nahi, mujhe pata nahi, koi baat nahi, chinta mat karo, dhanyavaad, shukriya, theek hai, thik hai, accha, acha, haan, haa, nahi, nhi, kya hua, kya kar rahe ho, kaise ho, kahan ho, kaha ho, kidhar ho, aa raha hu, aata hu, aa rahe hai, pahuch gaya, pahunch gaye, pahunch jana, milte hai, ruko, chalo, jaldi aao, jaldi, abhi, kal subah, aaj raat, shaam ko, baje tak, baje, ghanta lagega, ghanta, minute, bhai, yaar, didi, bhaiya, sab log, sab, saath mein, ghar, khana, paani, paise, gaadi, rasta, mandir, station pe, bus stand, wait kar rahe hai, kar raha hu, kar rahi hu, kar raha, nahi kar raha, kaam nahi kar raha, ho gaya, ho jayega, nikal rahe hai, nikalna hai, ready rehna, dhyan rakhna, me, pe, par, ka, ki, ke, ko, se, hai, hain, tha, thi, ho, hu, hum, tum, aap, main, ye, wo, kya, kab, kaun, kyun, kaise,",
  r"pharmacy, medical store, emergency, hospital, police, doctor, medicine, ambulance, I need help, please help, call me, call you, I will call you, missed call, network is weak, no signal, no internet, wifi is not working, battery is low, my phone will switch off, charging, charger, power bank, Bluetooth, location, share your location, send your location, live location, map, address, landmark, near the, in front of the, behind the, next to the, opposite the, main gate, entrance, exit, parking, airport, railway station, platform, bus stop, bus stand, metro, taxi, cab, auto, driver, traffic, ticket counter, ticket, booking, cancelled, delayed, late, early, earlier, check in, check out, room keys, room number, reception, lobby, hotel, rooftop, restaurant, breakfast, lunch, dinner, coffee, tea, water, tap water, bottled water, food, market, shopping, wallet, bag, passport, ID card, money, cash, beach, temple, fort, museum, lake, river, boat ride, sunset point, sunrise, hill, trek, guide, tour, photos, crowd, queue, rain, cold, hot, weather, lost, found, safe, unsafe, careful, stay together, don't go alone, come back, waiting for you, on the way, almost there, I'm here, I'm outside, I'm inside, I'm stuck, reached safely, reached the hotel, I'm at the hotel, see you soon, see you there, let's meet at, let's go, good morning, good night, good evening, everyone, guys, tomorrow morning, tonight, this evening, yesterday, in 10 minutes, in 5 minutes, half an hour, one hour, what time, how much, how far, how long, which way, which one, what happened, what should I do, are you okay, are you ok, are you safe, is everyone okay, has anyone seen, does anyone have, who has the, I think we should, I lost my, I'm fine, I'm okay, all good, no problem, sorry, thank you, thanks, please send me, please, okay, ok, yes, no, sure, maybe, wait, coming, going, leaving, already, still, now, later, soon, today, here, there, where, when, what, why, how, who, which, did you, can you, could you, do you, will you, would you, should we, I can't, I don't, I didn't, I will, I have, I am, we are, we will, they are, there is a, there are, it is, it's, that's, don't, can't, won't, is the, at the, in the, on the, to the, from the, for the, with the, of the, and the, the, and, for, with, from, about, your, you, are, this, that, have, has, was, were, be, to, of, in, on, at, is, it, a, I,",
  r"where are you? I'm at the hotel. Where are you? Are you okay? on my way. coming now. I'm here. ok. okay. hello. hi.",
];
