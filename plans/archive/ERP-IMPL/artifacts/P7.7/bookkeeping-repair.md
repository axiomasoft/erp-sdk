# Closure bookkeeping repair

First terminal append was rejected by the Task decision schema because new D70
omitted the required `## Почему` heading. No terminal event was appended and the
first finalize had no terminal journal to reconcile. Added the rationale heading
without changing D70's accepted scope/requirements; retried the same durable run.
The corrected append/finalize succeeded. No SDK code or validation result changed.
See finalize-repair.json and terminal-receipt.json for the accepted result.

Shared plan/journal Layout migration belongs to the owner. The closing commit
stages only P7.7's new start/terminal events atop the existing committed journal;
all accumulated owner events remain intact in the working file. Generated shared
phase/index/status/decision views stay in the existing working migration. P7.7's
spec/state/bundle and closure artifacts are committed independently.
