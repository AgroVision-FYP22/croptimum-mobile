/// Pests a farmer may name, for the reader of pest names.
///
/// The key is the name as the offline pest pack lists it in
/// `knowledge_packs/pest/catalog.json`; the pack finds only its own names, so a
/// test checks each key against it. The value holds other names of the same
/// pest or group. A name for something wider or different is left out: the pack
/// has the greenhouse whitefly but not "whitefly". Its army worm is a rice
/// species, while a farmer who says "armyworm" may well mean the fall armyworm
/// on maize, so the bare word is not read as the pack's. Those are in [otherPestNames].
const packPestNames = <String, List<String>>{
  // Groups.
  'Thrips': ['thrip'],
  'aphids': ['aphid', 'plant lice', 'plant louse', 'greenfly'],
  'Cicadellidae': ['leafhopper', 'leaf hopper', 'jassid'],
  'red spider': ['spider mite', 'red spider mite', 'two spotted spider mite'],
  'flea beetle': [],
  'blister beetle': [],
  'grub': ['white grub', 'root grub'],
  'Locustoidea': ['locust', 'grasshopper'],
  'wireworm': ['wire worm'],
  // Rice.
  'brown plant hopper': ['brown planthopper', 'bph'],
  'white backed plant hopper': [
    'white backed planthopper',
    'whitebacked planthopper',
    'whitebacked plant hopper',
  ],
  'rice leaf roller': [
    'paddy leaf roller',
    'rice leaf folder',
    'rice leaffolder',
    'paddy leaf folder',
  ],
  'yellow rice borer': [
    'yellow stem borer',
    'yellow rice stem borer',
    'yellow paddy borer',
  ],
  'asiatic rice borer': ['striped stem borer', 'striped rice borer'],
  'rice gall midge': ['paddy gall midge'],
  'rice water weevil': [],
  'rice leafhopper': [
    'paddy leafhopper',
    'paddy leaf hopper',
    'rice green leafhopper',
  ],
  // Other field crops, vegetables and fruit.
  'mole cricket': [],
  'black cutworm': ['black cut worm'],
  'army worm': [
    'paddy armyworm',
    'paddy army worm',
    'northern armyworm',
    'oriental armyworm',
  ],
  'beet army worm': ['beet armyworm', 'spodoptera exigua'],
  'cabbage army worm': ['cabbage armyworm'],
  'corn borer': ['asian corn borer', 'asian maize borer'],
  'Prodenia litura': [
    'spodoptera litura',
    'tobacco caterpillar',
    'tobacco cutworm',
  ],
  'Scirtothrips dorsalis Hood': ['chilli thrips', 'chili thrips'],
  'Trialeurodes vaporariorum': ['greenhouse whitefly', 'glasshouse whitefly'],
  'Dacus dorsalis(Hendel)': ['oriental fruit fly', 'bactrocera dorsalis'],
  'Phyllocnistis citrella Stainton': ['citrus leaf miner', 'citrus leafminer'],
  'Icerya purchasi Maskell': ['cottony cushion scale'],
  'Mango flat beak leafhopper': ['mango hopper', 'mango leafhopper'],
};

/// Pests the pack does not list. Naming one lets the pest agent say that it has
/// no guidance, instead of the app asking for a photo of a pest the farmer has
/// already named. Each entry is one pest with its other names. Words with
/// another common meaning (worm, bug, fly, hopper, scale, rat, ant) are left
/// out.
const otherPestNames = <List<String>>[
  ['whitefly', 'white fly'],
  ['fall armyworm', 'fall army worm', 'sena caterpillar'],
  ['armyworm', 'army worm'],
  ['mealybug', 'mealy bug'],
  ['stem borer', 'stemborer'],
  ['fruit fly', 'melon fly'],
  [
    'fruit borer',
    'shoot borer',
    'shoot and fruit borer',
    'fruit and shoot borer',
  ],
  ['pod borer'],
  ['leaf miner', 'leafminer'],
  ['leaf folder', 'leaffolder', 'leaf roller'],
  ['gall midge'],
  ['cutworm', 'cut worm'],
  ['diamondback moth', 'diamond back moth'],
  ['planthopper', 'plant hopper'],
  ['paddy bug', 'rice bug'],
  ['scale insect'],
  ['rhinoceros beetle', 'black beetle'],
  ['red palm weevil', 'red weevil'],
  ['banana weevil', 'rhizome weevil'],
  ['rice weevil'],
  ['bean fly'],
  ['epilachna beetle', 'spotted beetle'],
  ['tea tortrix'],
  ['shot hole borer', 'shot-hole borer'],
  ['broad mite', 'yellow mite'],
  ['coconut mite'],
  ['nematode', 'eelworm'],
  ['golden apple snail', 'apple snail'],
];
