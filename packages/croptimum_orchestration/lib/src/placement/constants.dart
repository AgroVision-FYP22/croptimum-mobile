/// Conservative pilot defaults. Reference values and weights must be calibrated
/// per evaluation cohort before making performance claims.
const placementDefaultMaxObservationAge = Duration(seconds: 15);
const placementDefaultReferenceLatency = Duration(seconds: 30);
const placementDefaultReferenceEnergyMicrojoules = 1000000;
const placementDefaultReferenceTransferBytes = 100000;
const placementDefaultTimeWeight = 0.50;
const placementDefaultEnergyWeight = 0.25;
const placementDefaultTransferWeight = 0.10;
const placementDefaultFailureWeight = 0.15;
const placementMaximumRatio = 2.0;
const placementHysteresisFraction = 0.10;

const placementPublicPrivacyClass = 'public';
const placementLocationPrivacyClass = 'location';
const placementCropContextPrivacyClass = 'crop_context';
const placementImagePrivacyClass = 'image';
