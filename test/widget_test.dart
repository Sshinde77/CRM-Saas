import 'package:flutter_test/flutter_test.dart';

import 'package:crm_saas/app.dart';

void main() {
  testWidgets('app loads login screen', (WidgetTester tester) async {
    await tester.pumpWidget(const BeassuiteApp());

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Sign in to your workspace to continue'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });
}
