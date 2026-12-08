import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/presentation/profile/privacy_policy_screen.dart';

void main() {
  testWidgets('both notices open locally and return to sign-in', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: WelcomeLegalNotice()),
    ));
    for (final title in ['Terms and Conditions', 'Privacy Policy']) {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, title), findsOneWidget);
      expect(find.byType(SelectionArea), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });
}
