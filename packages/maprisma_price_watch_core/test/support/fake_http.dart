import 'dart:io';

export 'package:maprisma_price_watch_core/testing.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();
