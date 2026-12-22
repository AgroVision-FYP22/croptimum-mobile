import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Crop names in the shape the soil pack gives them.
const testCropNames = <SoilCropName>[
  (name: 'bean', cropId: 'bean'),
  (name: 'brinjal', cropId: 'brinjal'),
  (name: 'chilli', cropId: 'chilli'),
  (name: 'lady\'s finger', cropId: 'okra'),
  (name: 'long bean', cropId: 'yard_long_bean'),
  (name: 'maize', cropId: 'maize'),
  (name: 'okra', cropId: 'okra'),
  (name: 'paddy', cropId: 'paddy'),
  (name: 'potato', cropId: 'potato'),
  (name: 'rice', cropId: 'paddy'),
  (name: 'sesame', cropId: 'sesame'),
  (name: 'til', cropId: 'sesame'),
  (name: 'tomato', cropId: 'tomato'),
  (name: 'yard-long bean', cropId: 'yard_long_bean'),
];

/// Gives only the crop names. Anything else fails the test.
class CropNamesOnly implements SoilKnowledge {
  CropNamesOnly({this.fail = false});

  bool fail;
  int calls = 0;

  @override
  Future<List<SoilCropName>> cropNames() async {
    calls++;
    if (fail) {
      throw PortException(PortErrorCode.corrupt, 'damaged');
    }
    return testCropNames;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
