const templateVersion = 'template-2';

/// Longest draft the Synthesizer will write for each task in the plan, in
/// characters, so a question with two parts gets twice the room. Optional lines
/// are dropped first to stay under it.
///
/// It holds every section of any disease in the offline guide with three
/// products, or what `selectFindings` chooses, with sources and warnings.
const maxDraftLength = 2600;

/// Most claims in a draft for each task in the plan.
const maxDraftClaims = 20;

const defaultLanguage = 'en';
