import 'package:budget/struct/defaultPreferences.dart';
import 'package:budget/struct/settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("coloured totals are turned on once and can be turned off", () {
    appStateSettings = {
      "accountColorfulAmountsWithArrows": false,
      "netTotalsColorful": false,
    };
    turnOnColorfulTotalsOnce();
    expect(appStateSettings["accountColorfulAmountsWithArrows"], true);
    expect(appStateSettings["netTotalsColorful"], true);

    appStateSettings["netTotalsColorful"] = false;
    turnOnColorfulTotalsOnce();
    expect(appStateSettings["netTotalsColorful"], false);
  });
}
