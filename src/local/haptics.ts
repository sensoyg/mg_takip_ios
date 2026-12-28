function hapticsPlugin() {
  return window.Capacitor?.Plugins?.MgtHaptics;
}

export function hapticLight(): void {
  try {
    void hapticsPlugin()?.impact?.({ style: 'light' })?.catch(() => undefined);
  } catch {
    // Haptics are optional outside native iOS.
  }
}

export function hapticMedium(): void {
  try {
    void hapticsPlugin()?.impact?.({ style: 'medium' })?.catch(() => undefined);
  } catch {
    // ignore
  }
}

export function hapticSuccess(): void {
  try {
    void hapticsPlugin()?.notification?.({ type: 'success' })?.catch(() => undefined);
  } catch {
    // ignore
  }
}

export function hapticError(): void {
  try {
    void hapticsPlugin()?.notification?.({ type: 'error' })?.catch(() => undefined);
  } catch {
    // ignore
  }
}

export function hapticSelection(): void {
  try {
    void hapticsPlugin()?.selection?.()?.catch(() => undefined);
  } catch {
    // ignore
  }
}
