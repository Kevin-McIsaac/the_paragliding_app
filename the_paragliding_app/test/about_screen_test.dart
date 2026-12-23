import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/presentation/screens/about_screen.dart';

void main() {
  testWidgets('the About screen credits SkyLines for live pilot data',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AboutScreen()));
    await tester.pump();

    expect(find.text('SkyLines - community gliding platform'), findsOneWidget);
    expect(find.textContaining('Live pilots: SkyLines API'), findsOneWidget);
  });
}
