import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { I18nProvider } from "@1person/core/i18n/react";
import enCommon from "../../locales/en/common.json";
import enOnboarding from "../../locales/en/onboarding.json";
import { CliInstallInstructions } from "./cli-install-instructions";

const TEST_RESOURCES = { en: { common: enCommon, onboarding: enOnboarding } };

const ligatureClasses = [
  "[font-variant-ligatures:none]",
  "[font-feature-settings:'liga'_0]",
];

describe("CliInstallInstructions", () => {
  it("disables font ligatures in CLI command code", () => {
    render(
      <I18nProvider locale="en" resources={TEST_RESOURCES}>
        <CliInstallInstructions />
      </I18nProvider>,
    );

    expect(screen.getByText("1p login --email you@example.com")).toHaveClass(
      ...ligatureClasses,
    );
  });

  it("teaches the commands the CLI actually has", () => {
    render(
      <I18nProvider locale="en" resources={TEST_RESOURCES}>
        <CliInstallInstructions />
      </I18nProvider>,
    );

    // The CLI is flat — login, pair and daemon are three separate
    // commands. There is no `setup` command.
    expect(
      screen.getByText("1p pair --workspace_id <workspace-uuid>"),
    ).toBeTruthy();
    expect(
      screen.getByText("1p daemon --runtime_id <runtime-uuid>"),
    ).toBeTruthy();
    expect(screen.queryByText("1person setup")).toBeNull();
  });
});
