import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'common.dart';

class RestaurantHome extends StatefulWidget {
  const RestaurantHome({super.key});
  @override
  State<RestaurantHome> createState() => _RestaurantHomeState();
}

class _RestaurantHomeState extends State<RestaurantHome> {
  StreamSubscription? sub;
  bool first = true;
  int pending = 0;

  @override
  void initState() {
    super.initState();
    final rid = session.restaurantId;
    if (rid.isEmpty) return;
    sub = db.collection('orders').where('restaurantId', isEqualTo: rid).where('status', isEqualTo: 'placed').snapshots().listen((s) {
      if (!mounted) return;
      final fresh = !first && s.docChanges.any((c) => c.type == DocumentChangeType.added);
      first = false;
      setState(() => pending = s.docs.length);
      if (fresh) ringAlert(context, '🔔 New order!', 'Open the Orders tab and tap Accept.');
    }, onError: (_) {});
  }

  @override
  void dispose() {
    sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (session.restaurantId.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('SwiftDrop Partner'), actions: [IconButton(icon: const Icon(Icons.logout), onPressed: logout)]),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('Your account is not linked to a restaurant yet.\nPlease ask the SwiftDrop admin to link it.', textAlign: TextAlign.center),
          ),
        ),
      );
    }
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: watch(() => Text(catalog.restaurantById(session.restaurantId)?.name ?? 'My Restaurant')),
          actions: [IconButton(icon: const Icon(Icons.logout), tooltip: 'Logout', onPressed: logout)],
          bottom: TabBar(labelColor: kOrange, indicatorColor: kOrange, tabs: [
            Tab(text: pending > 0 ? 'Orders ($pending new)' : 'Orders'),
            const Tab(text: 'Menu'),
            const Tab(text: 'Restaurant'),
            const Tab(text: 'Report'),
          ]),
        ),
        body: const TabBarView(children: [PartnerOrders(), PartnerMenu(), PartnerInfo(), PartnerReport()]),
      ),
    );
  }
}

List<MapEntry<String, Json>> sortedOrders(List<QueryDocumentSnapshot<Json>> docs) {
  final l = docs.map((d) => MapEntry(d.id, d.data())).toList();
  l.sort((a, b) => (tsOf(b.value) ?? DateTime.now()).compareTo(tsOf(a.value) ?? DateTime.now()));
  return l;
}

class PartnerOrders extends StatelessWidget {
  const PartnerOrders({super.key});
  @override
  Widget build(BuildContext context) => Live(
        db.collection('orders').where('restaurantId', isEqualTo: session.restaurantId),
        (c, docs) {
          if (docs.isEmpty) return const Center(child: Text('No orders yet'));
          final l = sortedOrders(docs);
          return ListView(padding: const EdgeInsets.all(12), children: l.map((e) => orderManageCard(c, e.key, e.value)).toList());
        },
      );
}

class PartnerMenu extends StatelessWidget {
  const PartnerMenu({super.key});
  @override
  Widget build(BuildContext context) => watch(() {
        final rid = session.restaurantId;
        final mine = catalog.products.where((p) => p.restaurantId == rid).toList();
        return ListView(padding: const EdgeInsets.all(12), children: [
          FilledButton.icon(onPressed: () => productDialog(context, null, lockRestaurantId: rid), icon: const Icon(Icons.add), label: const Text('Add item')),
          const SizedBox(height: 8),
          if (mine.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No items yet. Tap "Add item".', textAlign: TextAlign.center)),
          ...mine.map((p) => Card(
                child: ListTile(
                  leading: pic(p.imageUrl, p.emoji, 48),
                  title: Text(p.name),
                  subtitle: Text('${p.cat} • ₹${p.price}${p.available ? '' : ' • SOLD OUT'}'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    Switch(value: p.available, activeColor: kOrange, onChanged: (v) => db.collection('products').doc(p.id).update({'available': v})),
                    IconButton(icon: const Icon(Icons.edit), onPressed: () => productDialog(context, p, lockRestaurantId: rid)),
                    IconButton(icon: const Icon(Icons.delete, color: Colors.red), onPressed: () => db.collection('products').doc(p.id).delete()),
                  ]),
                ),
              )),
        ]);
      });
}

class PartnerInfo extends StatefulWidget {
  const PartnerInfo({super.key});
  @override
  State<PartnerInfo> createState() => _PartnerInfoState();
}

class _PartnerInfoState extends State<PartnerInfo> {
  final n = TextEditingController();
  final cu = TextEditingController();
  final ad = TextEditingController();
  final em = TextEditingController();
  bool loaded = false;

  @override
  Widget build(BuildContext context) => watch(() {
        final r = catalog.restaurantById(session.restaurantId);
        if (r == null) return const Center(child: Text('Restaurant details not found. Ask admin.'));
        if (!loaded) {
          n.text = r.name;
          cu.text = r.cuisine;
          ad.text = r.address;
          em.text = r.emoji;
          loaded = true;
        }
        return ListView(padding: const EdgeInsets.all(16), children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeColor: kOrange,
            title: Text(r.open ? 'Restaurant is OPEN' : 'Restaurant is CLOSED', style: bold),
            subtitle: const Text('Customers cannot order when closed'),
            value: r.open,
            onChanged: (v) => db.collection('restaurants').doc(r.id).update({'open': v}),
          ),
          const Divider(),
          TextField(controller: n, decoration: const InputDecoration(labelText: 'Restaurant name')),
          TextField(controller: cu, decoration: const InputDecoration(labelText: 'Type (e.g. Biryani)')),
          TextField(controller: ad, decoration: const InputDecoration(labelText: 'Pickup address')),
          TextField(controller: em, decoration: const InputDecoration(labelText: 'Emoji')),
          const SizedBox(height: 16),
          bigBtn('Save details', () async {
            try {
              await db.collection('restaurants').doc(r.id).update({'name': n.text.trim(), 'cuisine': cu.text.trim(), 'address': ad.text.trim(), 'emoji': em.text.trim().isEmpty ? '🍽️' : em.text.trim()});
              if (context.mounted) snack(context, 'Saved ✅');
            } catch (e) {
              if (context.mounted) snack(context, 'Failed: $e');
            }
          }),
        ]);
      });
}

class PartnerReport extends StatelessWidget {
  const PartnerReport({super.key});
  @override
  Widget build(BuildContext context) => Live(
        db.collection('orders').where('restaurantId', isEqualTo: session.restaurantId),
        (c, docs) {
          final os = docs.map((d) => d.data()).toList();
          final active = os.where((o) => o['status'] != 'cancelled' && o['status'] != 'rejected').toList();
          final delivered = os.where((o) => o['status'] == 'delivered').toList();
          int sum(List<Json> l) => l.fold<int>(0, (a, o) => a + ((o['subtotal'] as num).toInt()));
          final sold = <String, int>{};
          for (final o in active) {
            for (final i in (o['items'] as List)) {
              final m = i as Map;
              sold[m['name'] as String] = (sold[m['name']] ?? 0) + (m['qty'] as num).toInt();
            }
          }
          final top = sold.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
          return ListView(padding: const EdgeInsets.all(12), children: [
            ListTile(title: const Text('Total orders'), trailing: Text('${os.length}', style: bold)),
            ListTile(title: const Text('Delivered orders'), trailing: Text('${delivered.length}', style: bold)),
            ListTile(title: const Text('Food sales (active orders)'), trailing: Text('₹${sum(active)}', style: bold)),
            ListTile(title: const Text('Food sales (delivered)'), trailing: Text('₹${sum(delivered)}', style: bold)),
            const Padding(padding: EdgeInsets.only(top: 12, bottom: 6), child: Text('Best selling items', style: bold)),
            if (top.isEmpty) const Text('No sales yet'),
            ...top.take(10).map((e) => ListTile(dense: true, title: Text(e.key), trailing: Text('${e.value} sold'))),
          ]);
        },
      );
}
