import 'package:edu_planner_ai/shared/widgets/lottie_helpers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';

void main() {
  testWidgets('the loading animation renders with its color delegates', (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(home: Center(child: AppLottie.loading())));
      // Let the asset load and the first frame resolve the delegate key paths.
      for (var i = 0; i < 20 && find.byType(LottieBuilder).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'fell back to the plain spinner');
  });
}
