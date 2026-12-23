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
}
