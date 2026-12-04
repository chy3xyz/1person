import { useT } from "../../../i18n";

// Human-readable copy for the back-end task failure reason enum. Surfaced
// in the agent detail Recent Work tab when a task ended in failure — the
// only place the front-end exposes failure_reason directly to the user.
//
// Lives next to the consuming tab (rather than in agents/presence) because
// failed tasks no longer have a top-level workload state; failure context
// is purely a detail-page concern now.
//
// The copy lives in the `agents` locale namespace, so the four languages
// get their own wording. The Zig backend writes only three of the reasons
// today — `agent_error` (the AI coding tool reported an error), `timeout`
// (the daemon gave the tool five minutes and killed it) and
// `runtime_offline` (the agent, workspace or issue the task pointed at was
// gone when the daemon picked it up). The remaining ones are part of the
// vocabulary the table allows, so a row written by an older server still
// renders something instead of an empty gap.
//
// An unknown reason returns undefined: the caller decides what to show
// instead, which is a generic translated label rather than the raw enum.
export function useFailureReasonLabel(): (reason: string) => string | undefined {
  const { t } = useT("agents");
  return (reason: string) => {
    switch (reason) {
      case "agent_error":
        return t(($) => $.task_failure.agent_error);
      case "timeout":
        return t(($) => $.task_failure.timeout);
      case "codex_semantic_inactivity":
        return t(($) => $.task_failure.codex_semantic_inactivity);
      case "runtime_offline":
        return t(($) => $.task_failure.runtime_offline);
      case "runtime_recovery":
        return t(($) => $.task_failure.runtime_recovery);
      case "manual":
        return t(($) => $.task_failure.manual);
      default:
        return undefined;
    }
  };
}
