import React from "react";
import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { AppearanceProvider, GlassScope, useAppearance, useGlass } from "./AppearanceProvider.jsx";

function Probe() {
  const { appearance } = useAppearance();
  const kit = useGlass();
  return <output data-testid="probe">{`${appearance}:${kit ? "kit" : "plain"}`}</output>;
}

beforeEach(() => {
  localStorage.clear();
  vi.stubGlobal("matchMedia", () => ({ matches: false }));
});

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
  localStorage.clear();
});

describe("single frosted appearance style", () => {
  it("always exposes classic and marks the document for the plain/classic stylesheet", () => {
    // A legacy Liquid Glass preference from an earlier build must not revive it.
    localStorage.setItem("tokentracker-appearance", "glass");
    render(
      <AppearanceProvider>
        <Probe />
      </AppearanceProvider>,
    );
    expect(screen.getByTestId("probe")).toHaveTextContent("classic:plain");
    expect(document.documentElement.dataset.appearance).toBe("classic");
    expect(localStorage.getItem("tokentracker-appearance")).toBe("glass");
  });

  it("never mounts the glass kit and renders GlassScope children directly", () => {
    render(
      <AppearanceProvider>
        <Probe />
        <GlassScope active={false}><span>{"panel"}</span></GlassScope>
      </AppearanceProvider>,
    );
    expect(screen.getByTestId("probe")).toHaveTextContent("classic:plain");
    expect(screen.getByText("panel")).toBeInTheDocument();
  });
});
