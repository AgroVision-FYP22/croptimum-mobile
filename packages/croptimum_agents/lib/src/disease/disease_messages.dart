/// English wording of disease answers.
///
/// The Sinhala and Tamil catalogs carry this same English text until it is
/// translated and reviewed, as for the soil agent: the app answers in English
/// only for now, and every catalog must hold every key.
///
/// No message here names a product or an amount. Such text only ever comes
/// from `{text}`, which is copied from the knowledge pack.
const diseaseMessagesEn = <String, String>{
  'disease.identified': 'The photo most likely shows: {name}.',
  'disease.possibilities': 'It could be one of: {names}.',
  'disease.healthy': 'The photo looks most like a healthy {crop} leaf.',
  'disease.pest': 'The damage in the photo looks most like a pest: {name}.',
  'disease.not_probability':
      'This is a ranking from the photo, not a certainty or a confirmed '
      'diagnosis.',
  'disease.guidance_intro': 'Guidance for {name}:',
  'disease.symptoms': 'Symptoms: {text}',
  'disease.cause': 'Cause: {text}',
  'disease.conditions': 'When it spreads: {text}',
  'disease.prevention': 'Prevention: {text}',
  'disease.cultural_control': 'Farm practices: {text}',
  'disease.resistant_varieties': 'Resistant varieties: {text}',
  'disease.difference': 'How to tell them apart: {text}',
  'disease.source': 'Source: {title} ({date}).',
  'disease.uncertain': 'The photo does not clearly match one disease.',
  'disease.no_match':
      'The photo does not match well with anything the offline check knows '
      'for {crop}.',
  'disease.photo_unusable':
      'The photo could not be used. Send a clear, close photo of one leaf.',
  'disease.photo_not_checked':
      'The photo was not checked for plant diseases, because the photo check '
      'is not available on this phone.',
  'disease.photo_quality_low':
      'The photo is blurred, dark or too bright, so the result is less '
      'reliable.',
  'disease.pest_no_advice':
      'It may be a pest and not a disease. The disease guide has no advice '
      'for pests.',
  'disease.uncalibrated':
      'How often this photo check is right has not been measured on photos '
      'from fields.',
  'disease.unreviewed': 'An expert has not reviewed this guidance yet.',
  'disease.no_guidance':
      'The offline disease guide has nothing on this for {name}.',
  'disease.products_only':
      'The offline disease guide has only these products for {name}, and no '
      'other advice.',
  'disease.several_names':
      'This could mean any of: {names}. Ask about one of them.',
  'disease.name_not_found':
      'The question does not name a disease that the offline guide lists for '
      '{crop}. Name the disease to look it up.',
  'disease.crop_not_covered':
      'The offline disease guide covers tomato, potato and capsicum, not '
      '{crop}.',
  'disease.crop_no_photo': 'The offline photo check does not cover {crop}.',
  'disease.products':
      'Products the Department of Agriculture lists for {name} (showing '
      '{shown} of {total}):',
  'disease.products_vector':
      'These act on the insect that spreads {name}, not on the virus. Products '
      'the Department of Agriculture lists (showing {shown} of {total}):',
  'disease.product': '- {text}',
  'disease.product_note': 'Note from the book: {text}',
  'disease.product_safety':
      'Follow the product label, and ask your Agriculture Instructor before '
      'spraying. Spray on a dry day.',
  'disease.no_treatment':
      'The offline guide has no Department of Agriculture product for {name}. '
      'This does not mean it cannot be treated: ask your Agriculture '
      'Instructor before spraying.',
  'disease.treatment_needs_disease':
      'No product is given, because it is not certain which disease this is. '
      'Ask your Agriculture Instructor before spraying.',
  'disease.expired': 'The photo result has expired and is not used.',
  'disease.unavailable':
      'Plant disease information is not available right now.',
};
