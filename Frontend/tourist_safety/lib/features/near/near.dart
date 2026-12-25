// lib/features/near/near.dart
//
// "Near me": the places of one kind that are really nearest, for the map, Help and the chat's cards. The server joins
// Google with our own map; without it the phone's own Google search or the city guide on the phone answers.
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/net/connectivity_service.dart';
import '../../core/places/free_picture.dart';
import '../../core/places/place_photos.dart' show PhotoPlace;
import '../../core/places/places_client.dart';
import '../ai/assistant/assistant_tool_data.dart' show helpNear;
import '../ai/assistant/chat_v2_api.dart';
import '../guide/city_pack.dart' show CityPack, CityPacks, distanceKm;

/// What can be looked for with one tap. [id] is the server's name for it, [google] the types of the phone's own search,
/// [guide] its name in a city guide on the phone.
enum NearKind {
  pharmacy('Medical shop', Iconsax.health, Color(0xFF0B8F6A), ['pharmacy', 'drugstore'], 'pharmacy'),
  hospital('Hospital', Iconsax.hospital, Color(0xFFD93A3A), ['hospital'], 'hospital'),
  clinic('Doctor', Icons.medical_services_outlined, Color(0xFF1A8FA3), ['medical_clinic', 'doctor'], 'clinic'),
  police('Police', Iconsax.shield_security, Color(0xFF2F6FDE), ['police'], 'police'),
  toilets('Toilets', Icons.wc, Color(0xFF6B57C8), ['public_bathroom'], 'toilets'),
  atm('ATM', Iconsax.money_4, Color(0xFF3B7D3F), ['atm'], 'atm'),
  exchange('Money exchange', Icons.currency_exchange, Color(0xFF5E7A2E), []),
  information('Tourist office', Iconsax.info_circle, Color(0xFF3A78B5), ['tourist_information_center', 'visitor_center'], 'information'),
  food('Food', Icons.restaurant_outlined, Color(0xFFE8710A), ['restaurant']),
  veg('Vegetarian', Icons.eco_outlined, Color(0xFF2E8B57), ['vegetarian_restaurant']),
  tea('Tea, coffee', Iconsax.coffee, Color(0xFF8A5A2B), ['cafe', 'coffee_shop']),
  bakery('Bakery, sweets', Iconsax.cake, Color(0xFFC2527E), ['bakery', 'dessert_shop', 'ice_cream_shop']),
  shop('Water, snacks', Iconsax.shop, Color(0xFF1987A8), ['convenience_store', 'supermarket']),
  market('Market', Icons.storefront_outlined, Color(0xFFB5562A), ['market', 'farmers_market', 'flea_market']),
  phone('Mobile shop', Icons.phone_android, Color(0xFF5B6472), ['cell_phone_store']),
  laundry('Laundry', Icons.local_laundry_service_outlined, Color(0xFF3C8DAD), ['laundry']),
  hotel('Stay', Iconsax.building, Color(0xFF5865C9), ['lodging']),
  hostel('Hostel', Icons.single_bed_outlined, Color(0xFF7A56B3), ['hostel']),
  sight('Sights', Iconsax.camera, Color(0xFFB9821A), ['tourist_attraction']),
  view('Viewpoints', Icons.landscape_outlined, Color(0xFF4B7F52), ['scenic_spot', 'observation_deck']),
  station('Station', Icons.train_outlined, Color(0xFF4A5F73), ['train_station', 'subway_station'], 'transport'),
  bus('Bus stop', Iconsax.bus, Color(0xFF1C7C8C), ['bus_station', 'bus_stop'], 'transport'),
  taxi('Auto, taxi', Iconsax.car, Color(0xFFA67C00), ['taxi_stand']),
  fuel('Petrol', Iconsax.gas_station, Color(0xFF9B3D6B), ['gas_station'], 'fuel'),
  ev('EV charging', Icons.ev_station_outlined, Color(0xFF1F9D62), ['electric_vehicle_charging_station']),
  parking('Parking', Icons.local_parking, Color(0xFF3F63B8), ['parking']),
  repair('Vehicle repair', Icons.build_outlined, Color(0xFF7B6A58), ['car_repair']),
  luggage('Luggage room', Icons.luggage_outlined, Color(0xFF8C5E86), []);

  const NearKind(this.label, this.icon, this.color, this.google, [this.guide]);

  final String label;
  final IconData icon;
  final Color color;
  final List<String> google;
  final String? guide;

  String get id => name;

  /// One word, for a small tile.
  String get short => switch (this) {
    pharmacy => 'Medical',
    veg => 'Veg',
    tea => 'Tea',
    bakery => 'Bakery',
    shop => 'Shop',
    bus => 'Bus',
    taxi => 'Taxi',
    exchange => 'Exchange',
    information => 'Tourist info',
    phone => 'Mobile',
    view => 'Views',
    ev => 'Charging',
    repair => 'Repair',
    luggage => 'Luggage',
    _ => label,
  };

  /// What else people call it, for the search in "Show on map".
  String get words => switch (this) {
    pharmacy => 'medicine pharmacy chemist tablets dawa',
    hospital => 'emergency casualty ambulance',
    clinic => 'clinic physician',
    police => 'thana chowki help',
    toilets => 'washroom bathroom restroom wc loo',
    atm => 'cash money bank',
    exchange => 'forex currency dollars',
    information => 'help desk tourist information',
    food => 'restaurant lunch dinner breakfast meal thali khana dhaba',
    veg => 'vegetarian vegan jain food',
    tea => 'chai cafe coffee',
    bakery => 'cake sweets mithai dessert ice cream',
    shop => 'water snacks grocery kirana supermarket',
    market => 'bazaar shopping souvenirs',
    phone => 'sim recharge charger power bank',
    laundry => 'wash clothes dhobi',
    hotel => 'hotel lodge room guest house homestay resort',
    hostel => 'dormitory backpackers bed',
    sight => 'attractions monuments fort temple museum see',
    view => 'sunset sunrise photo spots scenic',
    station => 'railway train metro',
    bus => 'bus stand depot',
    taxi => 'auto rickshaw cab',
    fuel => 'petrol diesel cng gas pump',
    ev => 'electric charger charging',
    parking => 'car bike park',
    repair => 'mechanic puncture garage tyre',
    luggage => 'cloak room lockers bags storage',
  };

  static NearKind? of(Object? id) => values.where((k) => k.name == id).firstOrNull;
}

/// Up to here a place is a walk away and may be called near; beyond that it takes a ride.
const onFootMetres = 3500;

/// 180 m · 1.4 km · 13 km
String metresText(num metres) {
  if (metres < 995) return '${metres < 10 ? 10 : (metres / 10).round() * 10} m';
  final km = metres / 1000;
  if (km >= 9.95) return '${km.round()} km';
  final t = km.toStringAsFixed(1);
  return '${t.endsWith('.0') ? t.substring(0, t.length - 2) : t} km';
}

@immutable
class NearPlace {
  const NearPlace({
    required this.name,
    required this.lat,
    required this.lng,
    this.metres,
    this.walkMin,
    this.about = false,
    this.fromMetres,
    this.fromMin,
    this.openNow,
    this.opens,
    this.closes,
    this.hours,
    this.phone,
    this.rating,
    this.ratings,
    this.price,
    this.address,
    this.googleId,
    this.emergency = false,
    this.picture,
    this.why,
  });

  /// One item of the server's `/v2/near` answer or of a `place_list` card.
  factory NearPlace.fromJson(Map<String, Object?> j) {
    DateTime? time(Object? v) => v is String ? DateTime.tryParse(v) : null;
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    return NearPlace(
      name: text(j['name']) ?? 'Place',
      lat: (j['lat'] as num?)?.toDouble() ?? 0,
      lng: (j['lng'] as num?)?.toDouble() ?? 0,
      metres: (j['distance_m'] as num?)?.round(),
      walkMin: (j['walk_min'] as num?)?.round(),
      about: j['rough'] == true,
      fromMetres: (j['from_m'] as num?)?.round(),
      fromMin: (j['from_min'] as num?)?.round(),
      openNow: j['open_now'] as bool?,
      opens: time(j['opens']),
      closes: time(j['closes']),
      hours: text(j['hours']),
      phone: text(j['phone']),
      rating: (j['rating'] as num?)?.toDouble(),
      ratings: (j['ratings'] as num?)?.round(),
      price: (j['price'] as num?)?.toInt(),
      address: text(j['address']),
      googleId: text(j['gid']),
      emergency: j['emergency'] == true || j['emergency'] == 'yes',
      picture: FreePicture.from(j['picture']),
      why: text(j['why']),
    );
  }

  final String name;

  /// Why it stands high for them: "You like street food".
  final String? why;
  final double lat;
  final double lng;

  /// The way there from where they are, on foot when it is known; null when it is not known from where.
  final int? metres;
  final int? walkMin;

  /// [metres] is only about right.
  final bool about;

  /// The way from the place they asked to look around, which stands above the list.
  final int? fromMetres;
  final int? fromMin;
  final bool? openNow;
  final DateTime? opens;
  final DateTime? closes;

  /// Opening hours as our own map has them, e.g. "24/7" or "Mo-Sa 09:00-21:00".
  final String? hours;
  final String? phone;
  final double? rating;
  final int? ratings;

  /// 0 free, 1 cheap to 4 very expensive.
  final int? price;
  final String? address;
  final String? googleId;
  final bool emergency;

  /// A sight of our guide has one.
  final FreePicture? picture;

  /// How Google's photos of it are found.
  PhotoPlace get photos => (googleId: googleId, name: name, lat: lat, lng: lng);

  /// "180 m, 3 min walk", "About 450 m"; "11 km from you" beside the way from another place.
  String? get way {
    final m = metres;
    if (m == null) return null;
    final t = about ? 'About ${metresText(m)}' : _walk(m, walkMin);
    return fromWay == null ? t : '$t from you';
  }

  /// "580 m, 8 min walk from there".
  String? get fromWay => fromMetres == null ? null : '${_walk(fromMetres!, fromMin)} from there';

  /// Longer walks than 45 minutes are only a distance.
  static String _walk(int m, int? min) => min == null || min > 45 ? metresText(m) : '${metresText(m)}, $min min walk';

  /// "Open until 10:30 pm", "Opens Fri 9:00 am", "Open 24 hours"; null when nobody says.
  String? opening({DateTime? now, bool use24h = false}) {
    final t = now ?? DateTime.now();
    String clock(DateTime v) {
      final c = use24h ? DateFormat('HH:mm').format(v) : DateFormat('h:mm a').format(v).toLowerCase();
      return v.day == t.day && v.month == t.month ? c : '${DateFormat('E').format(v)} $c';
    }

    // Tonight still: "midnight", "1:00 am", without tomorrow's name.
    String till(DateTime v) => !v.isAfter(t) || v.difference(t).inHours >= 12
        ? clock(v)
        : v.hour == 0 && v.minute == 0
        ? 'midnight'
        : DateFormat(use24h ? 'HH:mm' : 'h:mm a').format(v).toLowerCase();

    if (hours == '24/7') return 'Open 24 hours';
    return switch (openNow) {
      true => closes == null ? 'Open now' : 'Open until ${till(closes!)}',
      false => opens == null ? 'Closed now' : 'Opens ${clock(opens!)}',
      null => hours,
    };
  }

  /// The first number when several are listed ("+91 423 244 3999; +91 ...").
  String? get dial {
    final first = phone?.split(RegExp('[;,/]')).first.replaceAll(RegExp(r'[^\d+]'), '');
    return first == null || first.isEmpty ? null : first;
  }

  NearPlace withoutWay() => NearPlace(
    name: name,
    lat: lat,
    lng: lng,
    openNow: openNow,
    opens: opens,
    closes: closes,
    hours: hours,
    phone: phone,
    rating: rating,
    ratings: ratings,
    price: price,
    address: address,
    googleId: googleId,
    emergency: emergency,
    picture: picture,
  );
}

enum NearSource { server, phone, guide }

@immutable
class NearFound {
  const NearFound(this.places, this.source, {this.credit, this.flow});

  final List<NearPlace> places;
  final NearSource source;

  /// Whose texts these are: "Google Maps" must stand where its places are listed away from its map.
  final String? credit;

  /// How the server found them (its number there): goes along with a thumb.
  final String? flow;
}

/// Nothing could be searched: no internet and no guide for here.
class NearException implements Exception {
  const NearException(this.message);

  final String message;

  @override
  String toString() => message;
}

class NearApi {
  NearApi({
    Future<Object?> Function(Map<String, String> query)? server,
    Future<List<PlaceSummary>> Function(NearKind kind, double lat, double lng)? phone,
    Future<List<CityPack>> Function()? packs,
    bool Function()? offline,
  }) : _server = server ?? ((q) => ChatV2Api.instance.send('GET', '/v2/near', query: q)),
       _phone = phone ?? _search,
       _packs = packs ?? CityPacks.instance.onPhone,
       _offline = offline ?? (() => ConnectivityService.instance.current.offline);

  /// Replaced in tests.
  static NearApi instance = NearApi();

  final Future<Object?> Function(Map<String, String> query) _server;
  final Future<List<PlaceSummary>> Function(NearKind kind, double lat, double lng) _phone;
  final Future<List<CityPack>> Function() _packs;
  final bool Function() _offline;
  final _kept = <NearKind, ({double lat, double lng, DateTime at, int asked, NearFound found})>{};

  /// The places of [kind] nearest to a point, best first. What was found less than ten minutes ago within 80 m of there
  /// is given again. Throws [NearException] when nobody can answer.
  Future<NearFound> find(NearKind kind, double lat, double lng, {int limit = 8}) async {
    final old = _kept[kind];
    if (old != null &&
        DateTime.now().difference(old.at) < const Duration(minutes: 10) &&
        old.asked >= limit &&
        distanceKm(lat, lng, old.lat, old.lng) < 0.08) {
      return old.found;
    }
    if (!_offline()) {
      try {
        final j = await _server({'lat': '$lat', 'lng': '$lng', 'kind': kind.id, 'limit': '$limit'}) as Map;
        final places = [for (final p in (j['places'] as List).whereType<Map>()) NearPlace.fromJson(p.cast<String, Object?>())];
        return _keep(kind, lat, lng, limit, NearFound(places, NearSource.server, credit: j['credit'] as String?, flow: j['flow_id'] as String?));
      } catch (e) {
        debugPrint('[near] server: $e');
      }
      try {
        final places = [
          for (final p in await _phone(kind, lat, lng))
            NearPlace(
              name: p.name,
              lat: p.latitude,
              lng: p.longitude,
              metres: (distanceKm(lat, lng, p.latitude, p.longitude) * 1000).round(),
              rating: p.rating,
              address: p.address,
              googleId: p.id,
            ),
        ];
        return _keep(kind, lat, lng, limit, NearFound(places.take(limit).toList(), NearSource.phone, credit: 'Google Maps'));
      } catch (e) {
        debugPrint('[near] phone: $e');
      }
    }
    final guides = await _packs();
    if (kind.guide case final g? when guides.any((p) => p.covers(lat, lng))) {
      return NearFound([
        for (final h in helpNear(guides, g, at: (lat: lat, lng: lng), n: limit))
          NearPlace(
            name: h.s.name,
            lat: h.s.lat,
            lng: h.s.lng,
            metres: h.km == null ? null : (h.km! * 1000).round(),
            hours: h.s.hours,
            phone: h.s.phone,
            emergency: h.s.emergency == 'yes',
          ),
      ], NearSource.guide);
    }
    throw NearException(
      _offline() ? 'No internet, and the city guide for this place is not on the phone.' : 'The search did not answer. Try again in a moment.',
    );
  }

  NearFound _keep(NearKind kind, double lat, double lng, int asked, NearFound f) {
    _kept[kind] = (lat: lat, lng: lng, at: DateTime.now(), asked: asked, found: f);
    return f;
  }

  /// What Google has no type for is searched by its name.
  static Future<List<PlaceSummary>> _search(NearKind kind, double lat, double lng) => kind.google.isEmpty
      ? PlacesClient.shared.searchText(kind.label, nearLat: lat, nearLng: lng)
      : PlacesClient.shared.searchNearby(latitude: lat, longitude: lng, includedTypes: kind.google);
}
