import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aquacam/app_theme.dart';
import 'package:aquacam/home_page.dart';

void main() {
  testWidgets('home offers host and viewer roles', (tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.theme, home: const HomePage()),
    );
    await tester.pump();

    expect(find.text('Share this phone'), findsOneWidget);
    expect(find.text('View another camera'), findsOneWidget);
    expect(find.text('HOST'), findsOneWidget);
    expect(find.text('VIEWER'), findsOneWidget);
    expect(find.textContaining('No account'), findsOneWidget);
  });
}
