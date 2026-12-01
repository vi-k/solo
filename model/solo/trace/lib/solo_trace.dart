/// Logs of the real solo queue for a check against its TLA+ model.
///
/// [runSeed] drives a `SoloLanes` of `packages/solo` under `fakeAsync`
/// through the random scenario of a seed, [runTargeted] through a scenario
/// written for one mutation of the model; both give the log as JSON data,
/// and [encodeLog] writes it. `tool/model_check.py trace` checks the logs.
library;

export 'src/driver.dart'
    show ScenarioSize, runSeed, runTargeted, targetedMutant, targetedNames;
export 'src/journal.dart' show encodeLog;
