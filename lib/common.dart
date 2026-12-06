import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'app_config.dart';

const kOrange = Color(0xFFFC8019);
const kDark = Color(0xFF1C1C28);
const bold = TextStyle(fontWeight: FontWeight.bold);
const kCats = {
  'Biryani': '🍛',
  'Meals': '🍱',
  'Pizza': '🍕',
  'Burgers': '🍔',
  'Snacks': '🍟',
  'Groceries': '🛒',
  'Drinks': '🥤',
  'Sweets': '🍰',
};
const kFlow = ['placed', 'accepted', 'preparing', 'ready', 'assigned', 'picked', 'out', 'delivered'];
const kLabel = {
  'placed': 'Order Placed',
  'accepted': 'Accepted by restaurant',
  'preparing': 'Preparing your order',
  'ready': 'Ready - finding delivery partner',
  'assigned': 'Delivery partner assigned',
  'picked': 'Order picked up',
  'out': 'Out for delivery',
  'delivered': 'Delivered',
  'cancelled': 'Cancelled',
  'rejected': 'Rejected by restaurant',
};

FirebaseFirestore get db => FirebaseFirestore.instance;
FirebaseAuth get fbAuth => FirebaseAuth.instance;

typedef Json = Map<String, dynamic>;

// ================================================================ MODELS

class Product {
  final String id;
  final Json d;
  Product(this.id, this.d);
  String get name => (d['name'] ?? '') as String;
  String get desc => (d['desc'] ?? '') as String;
  String get cat => (d['cat'] ?? 'Snacks') as String;
  String get emoji => (d['emoji'] ?? '🍽️') as String;
  String get shop => (d['shop'] ?? '') as String;
  String get restaurantId => (d['restaurantId'] ?? '') as String;
  String get imageUrl => (d['imageUrl'] ?? '') as String;
  int get price => ((d['price'] ?? 0) as num).toInt();
  bool get veg => (d['veg'] ?? true) as bool;
  bool get available => (d['available'] ?? true) as bool;
  double get rating => ((d['rating'] ?? 4.0) as num).toDouble();
}

class Restaurant {
  final String id;
  final Json d;
  Restaurant(this.id, this.d);
  String get name => (d['name'] ?? '') as String;
  String get cuisine => (d['cuisine'] ?? '') as String;
  String get emoji => (d['emoji'] ?? '🍽️') as String;
  String get address => (d['address'] ?? '') as String;
  bool get open => (d['open'] ?? true) as bool;
}

DateTime? tsOf(Json o) {
  final t = o['createdAt'];
  return t is Timestamp ? t.toDate() : null;
}

String fmt(DateTime? t) {
  if (t == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
}

String itemsText(Json o) => (o['items'] as List).map((i) {
      final m = i as Map;
      return '${m['name']} x${m['qty']}';
    }).join(', ');

void sortNewestFirst(List<Json> l) => l.sort((a, b) => (tsOf(b) ?? DateTime.now()).compareTo(tsOf(a) ?? DateTime.now()));

// ================================================================ STATE

class Catalog extends ChangeNotifier {
  List<Product> products = [];
  List<Restaurant> restaurants = [];
  Map<String, int> coupons = {};
  List<Json> myOrders = [];
  int deliveryCharge = 30;
  int freeAbove = 299;
  String supportPhone = '';
  final List<StreamSubscription> _subs = [];

  void start(String uid) {
    stop();
    _subs.add(db.collection('products').snapshots().listen((s) {
      products = s.docs.map((d) => Product(d.id, d.data())).toList()..sort((a, b) => a.name.compareTo(b.name));
      notifyListeners();
    }, onError: (_) {}));
    _subs.add(db.collection('restaurants').snapshots().listen((s) {
      restaurants = s.docs.map((d) => Restaurant(d.id, d.data())).toList()..sort((a, b) => a.name.compareTo(b.name));
      notifyListeners();
    }, onError: (_) {}));
    _subs.add(db.collection('coupons').snapshots().listen((s) {
      coupons = {for (final d in s.docs) d.id: ((d.data()['percent'] ?? 0) as num).toInt()};
      notifyListeners();
    }, onError: (_) {}));
    _subs.add(db.collection('settings').doc('config').snapshots().listen((d) {
      final m = d.data() ?? <String, dynamic>{};
      deliveryCharge = ((m['deliveryCharge'] ?? 30) as num).toInt();
      freeAbove = ((m['freeAbove'] ?? 299) as num).toInt();
      supportPhone = (m['supportPhone'] ?? '') as String;
      notifyListeners();
    }, onError: (_) {}));
    _subs.add(db.collection('orders').where('customerUid', isEqualTo: uid).snapshots().listen((s) {
      myOrders = s.docs.map((d) => <String, dynamic>{...d.data(), 'id': d.id}).toList();
      sortNewestFirst(myOrders);
      notifyListeners();
    }, onError: (_) {}));
  }

  void stop() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    products = [];
    restaurants = [];
    coupons = {};
    myOrders = [];
  }

  Product? productById(String id) {
    for (final p in products) {
      if (p.id == id) return p;
    }
    return null;
  }

  Restaurant? restaurantById(String id) {
    for (final r in restaurants) {
      if (r.id == id) return r;
    }
    return null;
  }

  bool isOpen(String rid) {
    final r = restaurantById(rid);
    return r == null ? true : r.open;
  }

  List<Product> get visible => products.where((p) => p.available && isOpen(p.restaurantId)).toList();
  List<Product> get trending => ([...visible]..sort((a, b) => b.rating.compareTo(a.rating))).take(5).toList();

  List<Product> get recent {
    final seen = <String>{};
    final out = <Product>[];
    for (final o in myOrders) {
      for (final i in (o['items'] as List)) {
        final id = (i as Map)['id'] as String;
        if (seen.add(id)) {
          final p = productById(id);
          if (p != null && p.available) out.add(p);
        }
      }
    }
    return out.take(6).toList();
  }
}

class Session extends ChangeNotifier {
  User? user;
  Json? profile;
  bool loading = true;
  Map<String, String>? signupData;
  StreamSubscription? _a;
  StreamSubscription? _p;

  void init() {
    _a = fbAuth.authStateChanges().listen((u) {
      user = u;
      _p?.cancel();
      profile = null;
      if (u == null) {
        catalog.stop();
        loading = false;
        notifyListeners();
        return;
      }
      loading = true;
      notifyListeners();
      catalog.start(u.uid);
      _p = db.collection('users').doc(u.uid).snapshots().listen((d) async {
        if (!d.exists) {
          final sd = signupData;
          await db.collection('users').doc(u.uid).set({
            'name': sd?['name'] ?? (u.email ?? 'User').split('@').first,
            'mobile': sd?['mobile'] ?? '',
            'email': u.email ?? '',
            'role': 'customer',
            'favs': <String>[],
            'addresses': <Map<String, dynamic>>[],
            'createdAt': FieldValue.serverTimestamp(),
          });
          signupData = null;
          return;
        }
        profile = d.data();
        loading = false;
        notifyListeners();
      }, onError: (_) {
        loading = false;
        notifyListeners();
      });
    });
  }

  String get uid => user?.uid ?? '';
  String get role => (profile?['role'] ?? 'customer') as String;
  String get restaurantId => (profile?['restaurantId'] ?? '') as String;
  String get name => (profile?['name'] ?? '') as String;
  String get mobile => (profile?['mobile'] ?? '') as String;
  String get email => (profile?['email'] ?? '') as String;
  List<Json> get addresses => ((profile?['addresses'] ?? []) as List).map((e) => Json.from(e as Map)).toList();
  Set<String> get favs => ((profile?['favs'] ?? []) as List).map((e) => e as String).toSet();

  Future<void> saveAddresses(List<Json> l) => db.collection('users').doc(uid).update({'addresses': l});
  Future<void> saveFavs(Set<String> s) => db.collection('users').doc(uid).update({'favs': s.toList()});
}

class Cart extends ChangeNotifier {
  final Map<String, int> qty = {};
  String? coupon;
  int couponPercent = 0;

  int q(String id) => qty[id] ?? 0;
  int get count => qty.values.fold<int>(0, (a, b) => a + b);
  List<Product> get lines => qty.keys.map(catalog.productById).whereType<Product>().toList();
  String get restaurantId => lines.isEmpty ? '' : lines.first.restaurantId;
  String get restaurantName => lines.isEmpty ? '' : lines.first.shop;
  int get subtotal => lines.fold<int>(0, (s, p) => s + p.price * q(p.id));
  int get discount => coupon == null ? 0 : (subtotal * couponPercent / 100).round();
  int get delivery => subtotal == 0 ? 0 : (subtotal >= catalog.freeAbove ? 0 : catalog.deliveryCharge);
  int get tax => ((subtotal - discount) * 0.05).round();
  int get total => subtotal - discount + delivery + tax;

  void add(String id) {
    qty[id] = q(id) + 1;
    notifyListeners();
  }

  void dec(String id) {
    final x = q(id);
    if (x <= 1) {
      qty.remove(id);
    } else {
      qty[id] = x - 1;
    }
    notifyListeners();
  }

  void setCoupon(String? c, int pct) {
    coupon = c;
    couponPercent = pct;
    notifyListeners();
  }

  void clear() {
    qty.clear();
    coupon = null;
    couponPercent = 0;
    notifyListeners();
  }
}

final catalog = Catalog();
final session = Session();
final cart = Cart();

Widget watch(Widget Function() b) => ListenableBuilder(listenable: Listenable.merge([session, catalog, cart]), builder: (context, child) => b());

Future<void> logout() async {
  cart.clear();
  await fbAuth.signOut();
}

// ================================================================ HELPERS

void snack(BuildContext c, String m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

void info(BuildContext c, String t, String m) => showDialog(
      context: c,
      builder: (ctx) => AlertDialog(
        title: Text(t),
        content: Text(m),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );

void ringAlert(BuildContext c, String t, String m) {
  SystemSound.play(SystemSoundType.alert);
  HapticFeedback.vibrate();
  showDialog(
    context: c,
    builder: (ctx) => AlertDialog(
      title: Text(t),
      content: Text(m),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );
}

Widget bigBtn(String t, VoidCallback? f) => SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton(onPressed: f, child: Text(t, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
    );

Widget logo(double s) => Container(
      width: s,
      height: s,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 20, offset: const Offset(0, 8))],
      ),
      child: Icon(kAppIcon, size: s * 0.6, color: kOrange),
    );

Widget vegMark(bool veg) {
  final c = veg ? Colors.green : Colors.red;
  return Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(border: Border.all(color: c, width: 1.5)),
    child: Center(child: Container(width: 6, height: 6, decoration: BoxDecoration(color: c, shape: BoxShape.circle))),
  );
}

Widget pic(String imageUrl, String emoji, double size) {
  final fallback = Center(child: Text(emoji, style: TextStyle(fontSize: size * 0.52)));
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: kOrange.withOpacity(0.12), borderRadius: BorderRadius.circular(14)),
    clipBehavior: Clip.antiAlias,
    child: imageUrl.isEmpty ? fallback : Image.network(imageUrl, width: size, height: size, fit: BoxFit.cover, errorBuilder: (a, b, c) => fallback),
  );
}

Widget tile(IconData i, String t, VoidCallback f) => ListTile(leading: Icon(i, color: kOrange), title: Text(t), trailing: const Icon(Icons.chevron_right), onTap: f);

/// Shows live results of a Firestore query.
class Live extends StatefulWidget {
  final Query<Json> query;
  final Widget Function(BuildContext, List<QueryDocumentSnapshot<Json>>) builder;
  const Live(this.query, this.builder, {super.key});
  @override
  State<Live> createState() => _LiveState();
}

class _LiveState extends State<Live> {
  late final Stream<QuerySnapshot<Json>> stream = widget.query.snapshots();
  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Json>>(
        stream: stream,
        builder: (c, s) {
          if (s.hasError) {
            return Center(child: Padding(padding: const EdgeInsets.all(20), child: Text('Could not load data.\n${s.error}', textAlign: TextAlign.center)));
          }
          if (!s.hasData) return const Center(child: CircularProgressIndicator(color: kOrange));
          return widget.builder(c, s.data!.docs);
        },
      );
}

Future<void> updateOrder(BuildContext context, String id, Json data) async {
  try {
    await db.collection('orders').doc(id).update(data);
  } catch (e) {
    if (context.mounted) snack(context, 'Failed: $e');
  }
}

/// Order card used by the Admin app and the Restaurant Partner app.
Widget orderManageCard(BuildContext context, String id, Json o) {
  final st = o['status'] as String;
  final List<Widget> actions = [];
  if (st == 'placed') {
    actions.add(FilledButton(onPressed: () => updateOrder(context, id, {'status': 'accepted'}), child: const Text('Accept')));
    actions.add(OutlinedButton(onPressed: () => updateOrder(context, id, {'status': 'rejected'}), child: const Text('Reject')));
  } else if (st == 'accepted') {
    actions.add(FilledButton(onPressed: () => updateOrder(context, id, {'status': 'preparing'}), child: const Text('Start preparing')));
  } else if (st == 'preparing') {
    actions.add(FilledButton(onPressed: () => updateOrder(context, id, {'status': 'ready'}), child: const Text('Ready for pickup')));
  }
  return Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('₹${o['total']} • ${fmt(tsOf(o))}', style: bold)),
          Chip(label: Text(kLabel[st] ?? st, style: const TextStyle(fontSize: 11)), visualDensity: VisualDensity.compact),
        ]),
        Text(itemsText(o)),
        Text('Restaurant: ${o['restaurantName']}', style: const TextStyle(color: Colors.black54)),
        Text('Customer: ${o['customerName']} • 📱 ${o['customerMobile']}'),
        Text('Deliver to: ${o['address']}', style: const TextStyle(color: Colors.black54)),
        if ((o['deliveryName'] ?? '') != '') Text('Delivery partner: ${o['deliveryName']} • 📱 ${o['deliveryMobile']}', style: const TextStyle(color: Colors.blue)),
        if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, children: actions)),
      ]),
    ),
  );
}

/// Add / edit item dialog. If [lockRestaurantId] is given, the item always belongs to that restaurant.
void productDialog(BuildContext context, Product? p, {String? lockRestaurantId}) {
  if (catalog.restaurants.isEmpty) {
    snack(context, 'Please add a restaurant / shop first');
    return;
  }
  final n = TextEditingController(text: p?.name ?? '');
  final d = TextEditingController(text: p?.desc ?? '');
  final pr = TextEditingController(text: p == null ? '' : '${p.price}');
  final em = TextEditingController(text: p?.emoji ?? '🍽️');
  final img = TextEditingController(text: p?.imageUrl ?? '');
  String cat = p?.cat ?? kCats.keys.first;
  String rid = lockRestaurantId ?? (catalog.restaurants.any((r) => r.id == p?.restaurantId) ? p!.restaurantId : catalog.restaurants.first.id);
  bool veg = p?.veg ?? true;
  bool avail = p?.available ?? true;
  showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(p == null ? 'Add item' : 'Edit item'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: n, decoration: const InputDecoration(labelText: 'Name')),
            TextField(controller: d, decoration: const InputDecoration(labelText: 'Description')),
            TextField(controller: pr, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price (₹)')),
            if (lockRestaurantId == null)
              DropdownButton<String>(
                value: rid,
                isExpanded: true,
                items: catalog.restaurants.map((r) => DropdownMenuItem(value: r.id, child: Text(r.name))).toList(),
                onChanged: (v) => setS(() => rid = v!),
              ),
            DropdownButton<String>(
              value: cat,
              isExpanded: true,
              items: kCats.keys.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
              onChanged: (v) => setS(() => cat = v!),
            ),
            TextField(controller: em, decoration: const InputDecoration(labelText: 'Emoji (used if no photo)')),
            TextField(controller: img, decoration: const InputDecoration(labelText: 'Photo link (optional, https://...)')),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(veg ? 'Vegetarian' : 'Non-vegetarian'), value: veg, onChanged: (v) => setS(() => veg = v)),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(avail ? 'Available' : 'Sold out'), value: avail, onChanged: (v) => setS(() => avail = v)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final price = int.tryParse(pr.text.trim());
              if (n.text.trim().isEmpty || price == null) {
                snack(context, 'Enter name and a valid price');
                return;
              }
              final r = catalog.restaurantById(rid);
              final data = {
                'name': n.text.trim(),
                'desc': d.text.trim(),
                'cat': cat,
                'emoji': em.text.trim().isEmpty ? '🍽️' : em.text.trim(),
                'restaurantId': rid,
                'shop': r?.name ?? '',
                'price': price,
                'veg': veg,
                'available': avail,
                'imageUrl': img.text.trim(),
                'rating': p?.rating ?? 4.0,
              };
              Navigator.pop(ctx);
              try {
                if (p == null) {
                  await db.collection('products').add(data);
                } else {
                  await db.collection('products').doc(p.id).set(data);
                }
              } catch (e) {
                if (context.mounted) snack(context, 'Could not save: $e');
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

// ================================================================ APP SHELL

class SwiftApp extends StatelessWidget {
  final Widget Function() home;
  const SwiftApp({super.key, required this.home});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: kAppTitle,
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: kOrange),
          scaffoldBackgroundColor: const Color(0xFFFAFAFA),
          appBarTheme: const AppBarTheme(backgroundColor: Colors.white, foregroundColor: kDark, elevation: 0),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              backgroundColor: kOrange,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
          navigationBarTheme: NavigationBarThemeData(indicatorColor: kOrange.withOpacity(0.2)),
        ),
        home: SplashScreen(home: home),
      );
}

class SplashScreen extends StatefulWidget {
  final Widget Function() home;
  const SplashScreen({super.key, required this.home});
  @override
  State<SplashScreen> createState() => _SplashState();
}

class _SplashState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late AnimationController c;

  @override
  void initState() {
    super.initState();
    c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..forward();
    Future.delayed(const Duration(milliseconds: 2200), () {
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => Root(home: widget.home)));
    });
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: kOrange,
        body: Center(
          child: FadeTransition(
            opacity: c,
            child: ScaleTransition(
              scale: CurvedAnimation(parent: c, curve: Curves.elasticOut),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                logo(110),
                const SizedBox(height: 20),
                const Text('SwiftDrop', style: TextStyle(fontSize: 36, fontWeight: FontWeight.bold, color: Colors.white)),
                const SizedBox(height: 6),
                Text(kRoleLabel, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      );
}

class Root extends StatelessWidget {
  final Widget Function() home;
  const Root({super.key, required this.home});

  @override
  Widget build(BuildContext context) => watch(() {
        if (session.loading) return const Scaffold(body: Center(child: CircularProgressIndicator(color: kOrange)));
        if (session.user == null) return const WelcomeScreen();
        if (session.profile == null) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('Could not load your account.\nCheck internet and that Firestore rules are published.', textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: logout, child: const Text('Logout')),
                ]),
              ),
            ),
          );
        }
        if (session.role == kRole) return home();
        if (session.role == 'customer' && kRole != 'customer') return const PendingScreen();
        return const WrongAppScreen();
      });
}

class PendingScreen extends StatelessWidget {
  const PendingScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              logo(90),
              const SizedBox(height: 20),
              const Text('Account created ✅', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text('Waiting for the SwiftDrop admin to activate this account as: $kRoleLabel.', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              const Text('Send this email to the admin:'),
              SelectableText(session.email, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: kOrange)),
              const SizedBox(height: 24),
              OutlinedButton(onPressed: logout, child: const Text('Logout')),
            ]),
          ),
        ),
      );
}

class WrongAppScreen extends StatelessWidget {
  const WrongAppScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.info_outline, size: 60, color: kOrange),
              const SizedBox(height: 16),
              Text('This account is a "${session.role}" account.\nPlease use the matching SwiftDrop app.', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 24),
              OutlinedButton(onPressed: logout, child: const Text('Logout')),
            ]),
          ),
        ),
      );
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  void go(BuildContext c, bool login) => Navigator.push(c, MaterialPageRoute(builder: (_) => AuthScreen(login: login)));

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kDark, Color(0xFF3A2A20), kOrange]),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(children: [
                const Spacer(),
                logo(120),
                const SizedBox(height: 24),
                const Text('SwiftDrop', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: Colors.white)),
                const SizedBox(height: 4),
                Text(kRoleLabel, style: const TextStyle(fontSize: 18, color: Colors.white, fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                Text(kTagline, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 15)),
                const Spacer(),
                bigBtn('Get Started', () => go(context, false)),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => go(context, true),
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white), minimumSize: const Size(0, 48)),
                      child: const Text('Login'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => go(context, false),
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white), minimumSize: const Size(0, 48)),
                      child: const Text('Sign Up'),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
              ]),
            ),
          ),
        ),
      );
}

class AuthScreen extends StatefulWidget {
  final bool login;
  const AuthScreen({super.key, required this.login});
  @override
  State<AuthScreen> createState() => _AuthState();
}

class _AuthState extends State<AuthScreen> {
  late bool login = widget.login;
  final nameC = TextEditingController();
  final mobC = TextEditingController();
  final emailC = TextEditingController();
  final passC = TextEditingController();
  String error = '';
  bool busy = false;

  InputDecoration deco(String l) => InputDecoration(labelText: l, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)));

  String niceError(Object e) {
    if (e is FirebaseAuthException) {
      switch (e.code) {
        case 'user-not-found':
        case 'wrong-password':
        case 'invalid-credential':
        case 'invalid-login-credentials':
          return 'Wrong email or password';
        case 'email-already-in-use':
          return 'This email is already registered. Please login.';
        case 'weak-password':
          return 'Password must be at least 6 characters';
        case 'invalid-email':
          return 'Please enter a valid email';
        case 'network-request-failed':
          return 'No internet connection';
        case 'too-many-requests':
          return 'Too many attempts. Please try again later.';
      }
      return 'Error: ${e.code}';
    }
    return 'Something went wrong: $e';
  }

  Future<void> submit() async {
    final email = emailC.text.trim();
    final pass = passC.text;
    if (!login) {
      if (nameC.text.trim().isEmpty || mobC.text.trim().length != 10) {
        setState(() => error = 'Please enter your name and a 10 digit mobile number');
        return;
      }
    }
    setState(() {
      busy = true;
      error = '';
    });
    try {
      if (login) {
        await fbAuth.signInWithEmailAndPassword(email: email, password: pass);
      } else {
        session.signupData = {'name': nameC.text.trim(), 'mobile': mobC.text.trim()};
        await fbAuth.createUserWithEmailAndPassword(email: email, password: pass);
      }
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) setState(() => error = niceError(e));
    }
    if (mounted) setState(() => busy = false);
  }

  void forgot() {
    final m = TextEditingController(text: emailC.text.trim());
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset password'),
        content: TextField(controller: m, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Your registered email')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await fbAuth.sendPasswordResetEmail(email: m.text.trim());
                if (mounted) snack(context, 'Reset link sent to your email. Check Inbox/Spam.');
              } catch (e) {
                if (mounted) snack(context, niceError(e));
              }
            },
            child: const Text('Send link'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(login ? 'Welcome back 👋' : 'Create your account', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(login ? 'Login with your email and password' : '$kRoleLabel • takes less than a minute', style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 24),
            if (!login) ...[
              TextField(controller: nameC, decoration: deco('Full name')),
              const SizedBox(height: 14),
              TextField(controller: mobC, keyboardType: TextInputType.phone, maxLength: 10, decoration: deco('Mobile number (10 digits)')),
            ],
            TextField(controller: emailC, keyboardType: TextInputType.emailAddress, decoration: deco('Email')),
            const SizedBox(height: 14),
            TextField(controller: passC, obscureText: true, decoration: deco('Password (min 6 characters)')),
            if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(error, style: const TextStyle(color: Colors.red))),
            const SizedBox(height: 20),
            bigBtn(busy ? 'Please wait...' : (login ? 'Login' : 'Sign Up'), busy ? null : submit),
            if (login) Center(child: TextButton(onPressed: forgot, child: const Text('Forgot password?', style: TextStyle(color: kOrange)))),
            Center(
              child: TextButton(
                onPressed: () => setState(() {
                  login = !login;
                  error = '';
                }),
                child: Text(login ? 'New here? Create account' : 'Already have an account? Login', style: const TextStyle(color: kOrange)),
              ),
            ),
          ]),
        ),
      );
}
