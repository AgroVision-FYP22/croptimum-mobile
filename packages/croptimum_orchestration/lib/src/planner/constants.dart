const plannerSchemaVersion = 1;
const defaultPlannerMaxOutputTokens = 512;
const defaultPlannerMaxResponseBytes = 8192;
const unsupportedPlannerAction = 'unsupported';

/// Room for one topic name.
const topicPlannerMaxOutputTokens = 8;

/// Room for two topic names, as the adapter was trained.
const trainedTopicPlannerMaxOutputTokens = 16;
