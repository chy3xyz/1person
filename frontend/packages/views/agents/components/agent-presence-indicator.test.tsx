// @vitest-environment jsdom

import { describe, it, expect, beforeEach } from "vitest";
import { render, cleanup } from "@testing-library/react";
import type { CellContext } from "@tanstack/react-table";
import { I18nProvider } from "@1person/core/i18n/react";
import type { AgentPresenceDetail } from "@1person/core/agents";
import enCommon from "../../locales/en/common.json";
import enAgents from "../../locales/en/agents.json";

import { AgentPresenceIndicator } from "./agent-presence-indicator";
import { createAgentColumns, type AgentRow } from "./agent-columns";

const TEST_RESOURCES = { en: { common: enCommon, agents: enAgents } };

// `capacity` is no longer part of AgentPresenceDetail. The server never
// checks max_concurrent_tasks before handing a task to a daemon, so there
// is no ceiling to divide the running count by. The fixture still carries
// one on purpose: a surface that renders a ratio would show it, and
// showing it is exactly what this file forbids.
type DetailWithCapacity = AgentPresenceDetail & { capacity?: number };

function makeDetail(
  overrides: Partial<DetailWithCapacity> = {},
): DetailWithCapacity {
  return {
    availability: "online",
    workload: "working",
    runningCount: 1,
    queuedCount: 0,
    ...overrides,
  };
}

function renderInI18n(node: React.ReactNode) {
  return render(
    <I18nProvider locale="en" resources={TEST_RESOURCES}>
      {node}
    </I18nProvider>,
  );
}

// Renders the agent list's workload cell, which is the second place a
// capacity ratio used to show up.
function renderWorkloadCell(presence: DetailWithCapacity) {
  const t = (() => "header") as unknown as Parameters<
    typeof createAgentColumns
  >[0]["t"];
  const columns = createAgentColumns({ onDuplicate: () => {}, t });
  const workload = columns.find((c) => c.id === "workload");
  if (!workload || typeof workload.cell !== "function") {
    throw new Error("workload column has no cell renderer");
  }
  const row = {
    original: {
      agent: { archived_at: null },
      presence,
    },
  } as unknown as AgentRow;
  return renderInI18n(
    workload.cell({
      row: row as unknown as CellContext<AgentRow, unknown>["row"],
    } as CellContext<AgentRow, unknown>),
  );
}

beforeEach(() => {
  cleanup();
});

describe("AgentPresenceIndicator", () => {
  it("shows the running count with no capacity denominator", () => {
    const { container } = renderInI18n(
      <AgentPresenceIndicator detail={makeDetail({ capacity: 6 })} />,
    );
    const text = container.textContent ?? "";
    expect(text).toContain("Working");
    expect(text).toContain("1");
    // The old rendering was "1 / 6" — a ratio against a limit nothing
    // enforces. No slash may survive.
    expect(text).not.toContain("/");
  });

  it("keeps the queued count separate from the running count", () => {
    const { container } = renderInI18n(
      <AgentPresenceIndicator
        detail={makeDetail({ runningCount: 2, queuedCount: 3, capacity: 6 })}
      />,
    );
    const text = container.textContent ?? "";
    expect(text).toContain("2");
    expect(text).toContain("3");
    expect(text).not.toContain("/");
  });
});

describe("agent list workload cell", () => {
  it("shows the running count with no capacity denominator", () => {
    const { container } = renderWorkloadCell(makeDetail({ capacity: 6 }));
    const text = container.textContent ?? "";
    expect(text).toContain("Working");
    expect(text).toContain("1");
    expect(text).not.toContain("/");
  });

  it("shows the queued count next to the running count", () => {
    const { container } = renderWorkloadCell(
      makeDetail({ runningCount: 2, queuedCount: 3, capacity: 6 }),
    );
    const text = container.textContent ?? "";
    expect(text).toContain("2");
    expect(text).toContain("3");
    expect(text).not.toContain("/");
  });
});
