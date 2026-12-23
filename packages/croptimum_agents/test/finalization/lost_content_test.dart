import 'package:croptimum_agents/src/finalization/lost_content.dart';
import 'package:test/test.dart';

/// Checked texts and rewordings from live runs with Qwen3-0.6B.
void main() {
  const rain =
      'Forecast rain for 2026-12-23: 2.6 mm.\n'
      'Expected temperature: 23.6 to 29.2 °C.';
  const maize = 'Basal: Urea 75, TSP 100, MOP 50 (your field: about 60.7 kg).';
  const photo =
      'The photo most likely shows: black cutworm.\n'
      'This is a ranking from the photo, not a certainty.';

  test('keeps a rewording that says everything', () {
    expect(
      losesContent(
        rain,
        'Rain of 2.6 mm is forecast for 2026-12-23, with an expected '
        'temperature between 23.6°C and 29.2°C.',
      ),
      isFalse,
    );
    expect(
      losesContent(
        'To pick the right table, tell me the variety age in months.',
        'To determine the right table, specify the variety age in months.',
      ),
      isFalse,
    );
  });

  test('notices a whole result that was dropped', () {
    expect(losesContent('$rain\n$maize', rain), isTrue);
    expect(
      losesContent('$photo\n$rain', 'The photo most likely shows a cutworm.'),
      isTrue,
    );
  });

  test('notices a dropped warning that has no number', () {
    expect(
      losesContent(photo, 'The photo most likely shows a black cutworm.'),
      isTrue,
    );
    expect(
      losesContent(
        'Your soil test shows pH 5. Check with your Agriculture Instructor '
            'before applying.',
        'Your soil test shows pH 5.',
      ),
      isTrue,
    );
  });

  test('notices a changed or invented number', () {
    expect(losesContent(maize, maize.replaceFirst('75', '57')), isTrue);
    expect(losesContent(maize, '$maize Repeat after 30 days.'), isTrue);
  });

  test('compares numbers by value, not by how they are written', () {
    expect(losesContent('Rainfall 2400 mm.', 'Rainfall 2,400 mm.'), isFalse);
    expect(losesContent('Soil pH 5.0.', 'Soil pH 5.'), isFalse);
    expect(losesContent('Lime 6450, 600.', 'Lime 6,450 and 600.'), isFalse);
  });

  test('reads Sinhala and Tamil words', () {
    const sinhala = 'මෙය අනාවැකියකි.\nපොහොර යෙදීමට පෙර උපදෙස් ගන්න.';
    const tamil = 'இது ஒரு முன்னறிவிப்பு.\nஉரம் இடும் முன் ஆலோசனை பெறவும்.';
    for (final text in [sinhala, tamil]) {
      expect(losesContent(text, text), isFalse);
      expect(losesContent(text, text.split('\n').first), isTrue);
    }
  });

  // Rewordings that the first version of this check let through.
  group('stays strict on what looks nearly the same:', () {
    const area = 'This is a forecast for the wider area, not for this field.';
    const place =
        'The place was taken from the town you named, so this is a forecast '
        'for that area, not for your field.';
    const source = 'Source: Tomato — Soil Requirements (copied 2026-08-27).';
    final cases = {
      'a warning that a similar one hides': ('$area\n$place', area),
      'a source line': (
        'Tomato soil needs lime.\n$source',
        'Tomato soil needs lime, copied 2026-08-27.',
      ),
      'swapped amounts': (
        'Basal: Urea 75, TSP 200, MOP 60.',
        'Basal: Urea 200, TSP 75, MOP 60.',
      ),
      'an amount list given to another stage': (
        'Week 4: Urea 75, MOP 60.\nWeek 8: Urea 90, MOP 70.',
        'Week 4: Urea 90, MOP 70.\nWeek 8: Urea 75, MOP 60.',
      ),
      'an invented end of a cut-off sentence': (
        'Move the seedlings after 4–6…',
        'Move the seedlings after 4–6 weeks.',
      ),
      'a lost "not"': (
        'The photo does not clearly match one pest.',
        'The photo does clearly match one pest.',
      ),
      'the opposite direction': (
        'Your soil is below that range (too acidic).',
        'Your soil is within that range (too acidic).',
      ),
    };
    for (final MapEntry(key: name, value: (checked, answer)) in cases.entries) {
      test(name, () {
        expect(losesContent(checked, checked), isFalse);
        expect(losesContent(checked, answer), isTrue);
      });
    }
  });

  group('added content', () {
    test('is a word of substance the checked text does not hold', () {
      const acidic = 'Your soil is below that range.';
      expect(addsContent(acidic, '$acidic It is ideal for beans.'), isTrue);
      expect(
        addsContent('Seedlings: 4 weeks.', 'Seedlings: 4 weeks after sowing.'),
        isTrue,
      );
      expect(addsContent(rain, '{"locale":"en-LK","text":"$rain"}'), isTrue);
    });

    test('is not a joining word or another form of a word', () {
      expect(addsContent(rain, 'Please expect these temperatures.'), isFalse);
      expect(addsContent(rain, rain), isFalse);
    });
  });
}
