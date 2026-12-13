# Croptimum Blackboard

Share turn context, task state, structured findings and evidence across workflow stages. Give workers read access to the inputs they need. The executor validates each result and commits it with the associated read versions and attempt status. Keep binary assets in private files and refer to them by identifier.

Use in-memory state for active workflow access and SQLite for recoverable state where needed. Add modules for snapshots, versioned commits, storage and committed events under `lib/src/` as those pieces are built. Choose which state survives a restart and design transaction boundaries before connecting the UI to event streams. Test duplicate results, stale commits, correction during execution and recovery from an interrupted write.
