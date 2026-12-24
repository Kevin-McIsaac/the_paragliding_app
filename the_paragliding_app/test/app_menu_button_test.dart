import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/presentation/widgets/common/app_menu_button.dart';

void main() {
  testWidgets('uses the app bar icon color and has a tooltip', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: const Scaffold(
          appBar: _TestAppBar(),
        ),
      ),
    );

    final icon = tester.widget<Icon>(find.byIcon(Icons.more_vert));
    expect(icon.color, isNull);
    expect(find.byTooltip('More Options'), findsOneWidget);
  });
}

class _TestAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _TestAppBar();

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(actions: const [AppMenuButton()]);
  }
}
