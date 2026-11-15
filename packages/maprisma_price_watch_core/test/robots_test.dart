import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:test/test.dart';

void main() {
  test('our group over *, longest match, Allow on a tie, wildcards', () {
    final r = RobotsRules.parse('''
User-agent: *
Disallow: /

User-agent: MaprismaPriceWatch
User-agent: OtherBot
Disallow: /checkout
Disallow: /*?session=
Allow: /checkout/info
Disallow: /*.pdf\$
''');
    expect(r.allows('/p/guitar'), isTrue);
    expect(r.allows('/checkout/cart'), isFalse);
    expect(r.allows('/checkout/info/shipping'), isTrue);
    expect(r.allows('/p/guitar?session=1'), isFalse);
    expect(r.allows('/manual.pdf'), isFalse);
    expect(r.allows('/manual.pdf?x'), isTrue);
    expect(r.allows('/robots.txt'), isTrue);
  });

  test('only * applies when we are not named; comments and empty Disallow', () {
    final r = RobotsRules.parse('User-agent: Googlebot\nDisallow: /\n\nUser-agent: * # all\nDisallow: /private\nDisallow:\n');
    expect(r.allows('/'), isTrue);
    expect(r.allows('/private/x'), isFalse);
    expect(RobotsRules.parse('').allows('/x'), isTrue);
    expect(RobotsRules.allowEverything().allows('/x'), isTrue);
    expect(RobotsRules.disallowEverything().allows('/x'), isFalse);
    expect(RobotsRules.parse('User-agent: *\nDisallow: /%E2%82%AC').allows('/%E2%82%AC/x'), isFalse);
  });
}
