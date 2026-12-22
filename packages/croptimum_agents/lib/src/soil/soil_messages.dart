/// English wording of soil answers.
///
/// The Sinhala and Tamil catalogs carry this same English text until it is
/// translated and reviewed: the local run answers in English only for now, and
/// every catalog must hold every key with the same placeholders.
const soilMessagesEn = <String, String>{
  'soil.fert_intro':
      'Department of Agriculture fertilizer recommendation for {crop} '
      '({label}), in {unit}:',
  'soil.fert_zone':
      'This table is for the {zone} zone; your field is in region {code}.',
  'soil.fert_stage': '{stage}: {amounts}.',
  'soil.fert_stage_field':
      '{stage}: {amounts} (your field: about {totals} kg).',
  'soil.fert_soil_test':
      'Amounts marked * should be confirmed with a soil test.',
  'soil.fert_note': 'Note: {note}',
  'soil.fert_field_rounded':
      'Field amounts are worked out from your field size and rounded, so '
      'they are approximate.',
  'soil.fert_acre':
      'One acre is about 0.4 hectare: use about 0.4 times '
      'these amounts per acre.',
  'soil.fert_choices':
      'The Department of Agriculture has different tables for {crop}: '
      '{choices}.',
  'soil.fert_choices_more':
      'The Department of Agriculture has different tables for {crop}: '
      '{choices}; and {count} more.',
  'soil.fert_need': 'To pick the right table, tell me {needs}.',
  'soil.fert_pick': 'Tell me which of these tables fits your field.',
  'soil.fert_no_table':
      'There is no fertilizer table for {crop} in the offline guides.',
  'soil.crop_unknown':
      'The offline soil guides do not list "{crop}" as a '
      'crop.',
  'soil.area_per_plant':
      'These amounts are per plant, so they are not worked out for your '
      'field size.',
  'soil.zone':
      'Your field is in agro-ecological region {code} ({zone} zone, {band}).',
  'soil.zone_soil':
      'Your field is in agro-ecological region {code} ({zone} zone, {band}). '
      'Main soils: {soil}.',
  'soil.rainfall': 'Typical yearly rainfall for this region: {rain} mm.',
  'soil.topsoil_ph': 'Topsoil pH (0–15 cm): {ph}, {band}.',
  'soil.topsoil_texture': 'Texture: {texture} ({clay}% clay, {sand}% sand).',
  'soil.topsoil_oc': 'Organic carbon: {oc}%, {level}.',
  'soil.topsoil_cec':
      'Nutrient holding capacity (CEC): {cec} cmol/kg, '
      '{level}.',
  'soil.topsoil_water':
      'Water the top 30 cm holds for plants: {awc} cm³ per cm³, {level}.',
  'soil.crop_ph_within':
      '{crop} grows best at pH {min} to {max}; the map pH here, {ph}, is '
      'within that range.',
  'soil.crop_ph_below':
      '{crop} grows best at pH {min} to {max}; the map pH here, {ph}, is '
      'below that range.',
  'soil.crop_ph_above':
      '{crop} grows best at pH {min} to {max}; the map pH here, {ph}, is '
      'above that range.',
  'soil.map_caveat':
      'These are modelled values for a 1 km square, not a test of your '
      'field. A soil test gives exact values.',
  'soil.no_soil_values': 'The soil map has no soil values for this spot.',
  'soil.no_crop_range':
      'The offline guides do not state a pH range for {crop}.',
  'soil.test_ph': 'Your soil test shows pH {ph}.',
  'soil.test_within':
      'Your soil test shows pH {ph}. {crop} grows best at pH {min} to {max}, '
      'so your soil is within that range.',
  'soil.test_below':
      'Your soil test shows pH {ph}. {crop} grows best at pH {min} to {max}, '
      'so your soil is below that range (too acidic).',
  'soil.test_above':
      'Your soil test shows pH {ph}. {crop} grows best at pH {min} to {max}, '
      'so your soil is above that range.',
  'soil.user_test': 'This uses the soil test result you gave.',
  'soil.lime_rows':
      'Agricultural lime to raise the top 15 cm to about pH 6.5, from pH '
      '{ph} (kg per hectare): {rates}.',
  'soil.lime_between':
      'Your pH falls between two rows of the table; no amount in between is '
      'worked out.',
  'soil.lime_edge':
      'Your pH is beyond the end of the table; the nearest row is shown.',
  'soil.lime_caveat':
      'This lime table is an international FAO example, not tested on Sri '
      'Lankan soils. Split large amounts over more than one season.',
  'soil.passage': '{heading}: {text}',
  'soil.source': 'Source: {title} ({date}).',
  'soil.source_confirm':
      'Source: {title} ({date}). Check with your Agriculture Instructor '
      'before applying.',
  'soil.unavailable': 'The offline soil guides could not answer this part.',
};
