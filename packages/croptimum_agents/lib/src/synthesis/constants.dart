const templateVersion = 'template-1';

/// Longest draft the Synthesizer will write for each task in the plan, in
/// characters, so a question with two parts gets twice the room. Optional lines
/// are dropped first to stay under it.
const maxDraftLength = 1200;

/// Most claims in a draft for each task in the plan.
const maxDraftClaims = 12;

const defaultLanguage = 'en';
