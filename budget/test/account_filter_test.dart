import 'package:budget/widgets/accountFilterChips.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("tapping an account shows only that one, tapping it again shows all", () {
    expect(walletFilterAfterTap([], "bank"), ["bank"]);
    expect(walletFilterAfterTap(["bank"], "savings"), ["savings"]);
    expect(walletFilterAfterTap(["bank"], "bank"), []);
    expect(walletFilterAfterTap(["bank"], null), []);
    // Several can be selected from the filter menu
    expect(walletFilterAfterTap(["bank", "savings"], "bank"), ["bank"]);
  });
}
