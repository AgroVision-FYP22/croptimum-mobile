const plannerSchemaVersion = 1;
const defaultPlannerMaxOutputTokens = 512;
const defaultPlannerMaxResponseBytes = 8192;
const unsupportedPlannerAction = 'unsupported';

/// Room for one topic name.
const topicPlannerMaxOutputTokens = 8;

/// Room for two names, as the adapter was trained.
const trainedPlannerMaxOutputTokens = 16;

/// Room for the longest plan of the whole-plan format, as in training.
const wholePlanMaxOutputTokens = 96;

/// The most tasks the whole-plan format allows.
const wholePlanMaxTasks = 4;
