import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'common.dart';
import 'screens.dart';
import 'firebase_config.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: firebaseOptions);
  session.init();
  runApp(SwiftApp(home: () => const RestaurantHome()));
}
