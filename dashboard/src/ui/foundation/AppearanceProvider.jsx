import React, { createContext, useContext, useEffect, useLayoutEffect, useMemo, useState } from "react";
import { isNativeEmbed, isNativeWindowsApp, onNativeSettings, requestNativeSettings } from "../../lib/native-bridge.js";

// Single UI style: frosted glass only. The WebGL Liquid Glass kit is gone, so
// `useGlass()` is always null and every control renders its plain light/dark
// variant. Windows still exposes its host appearance because the native
// Windows shell maps it to DWM Acrylic instead of web controls.
const CLASSIC_VALUE = Object.freeze({ appearance: "classic", setAppearance: () => {} });
const AppearanceContext = createContext(CLASSIC_VALUE);
const KitContext = createContext(null);

export function useAppearance() {
  return useContext(AppearanceContext);
}

export function useGlass() {
  return null;
}

// Settings panels keep their form state while hidden; without a glass kit
// there is nothing to scope, but the wrapper keeps the panel layout contract.
export function GlassScope({ children }) {
  return <>{children}</>;
}

function hostAppearance(value) {
  if (typeof window === "undefined") return "classic";
  return isNativeWindowsApp() && value === "glass" ? "glass" : "classic";
}

export function AppearanceProvider({ children }) {
  const [appearance, setAppearance] = useState(() => hostAppearance(null));
  const nativeHost = isNativeEmbed() || isNativeWindowsApp();

  useEffect(() => {
    if (!nativeHost) return undefined;
    const unsubscribe = onNativeSettings(({ appearance: next }) => {
      setAppearance(hostAppearance(next));
    });
    requestNativeSettings();
    return unsubscribe;
  }, [nativeHost]);

  useLayoutEffect(() => {
    const root = document.documentElement;
    root.dataset.appearance = "classic";
    return () => { delete root.dataset.appearance; };
  }, []);

  const value = useMemo(() => ({ appearance, setAppearance }), [appearance]);
  return (
    <AppearanceContext.Provider value={value}>
      <KitContext.Provider value={null}>{children}</KitContext.Provider>
    </AppearanceContext.Provider>
  );
}
