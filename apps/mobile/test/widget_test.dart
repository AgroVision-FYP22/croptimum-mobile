import 'package:croptimum_mobile/app/croptimum_app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('launches the Croptimum shell', (tester) async {
    await tester.pumpWidget(const CroptimumApp());

    expect(find.text('Croptimum'), findsOneWidget);
    expect(
      find.text('Crop analysis is unavailable in this build.'),
      findsOneWidget,
    );
  });
}
