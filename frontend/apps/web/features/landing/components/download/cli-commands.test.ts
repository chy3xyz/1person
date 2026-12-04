import { describe, expect, it } from "vitest";
import {
  DAEMON_CMD,
  INSTALL_CMD,
  LOGIN_CMD,
  PAIR_CMD,
} from "./cli-commands";

describe("landing CLI commands", () => {
  it("starts with the install command that puts the binary on PATH", () => {
    expect(INSTALL_CMD).toContain(
      "https://raw.githubusercontent.com/chy3xyz/1person/main/scripts/install.sh",
    );
  });

  it("uses the binary name the install command actually produces", () => {
    // The install script puts the binary on PATH as `1person`. The CLI
    // calls itself `1p` when it is built from source, so teaching `1p`
    // here would be "command not found" on the machine the user just set
    // up.
    for (const cmd of [LOGIN_CMD, PAIR_CMD, DAEMON_CMD]) {
      expect(cmd.startsWith("1person ")).toBe(true);
      expect(cmd.startsWith("1p ")).toBe(false);
    }
  });

  it("teaches the three commands the CLI actually has", () => {
    // The CLI is flat: login, pair and daemon are three separate
    // commands. There is no `setup` command.
    expect(LOGIN_CMD).toBe("1person login --email you@example.com");
    expect(PAIR_CMD).toBe("1person pair --workspace_id <workspace-uuid>");
    expect(DAEMON_CMD).toBe("1person daemon --runtime_id <runtime-uuid>");
    for (const cmd of [LOGIN_CMD, PAIR_CMD, DAEMON_CMD]) {
      expect(cmd).not.toContain("setup");
      expect(cmd).not.toContain("daemon start");
      expect(cmd).not.toContain("daemon status");
      expect(cmd).not.toContain("daemon logs");
      expect(cmd).not.toContain("config set");
    }
  });
});
