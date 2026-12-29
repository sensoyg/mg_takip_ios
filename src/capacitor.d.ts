interface NativeExternalPlugin {
  openUrl?: (options: { url: string }) => Promise<void>;
}

interface NativeLocalDbPlugin {
  execute?: (options: { sql: string; params?: Array<string | number | null> }) => Promise<void>;
  query?: <T = Record<string, unknown>>(options: {
    sql: string;
    params?: Array<string | number | null>;
  }) => Promise<{ rows: T[] }>;
  batch?: (options: {
    statements: Array<{ sql: string; params?: Array<string | number | null> }>;
  }) => Promise<void>;
}

interface NativeSecureStorePlugin {
  set?: (options: { key: string; value: string }) => Promise<void>;
  get?: (options: { key: string }) => Promise<{ value: string | null }>;
  remove?: (options: { key: string }) => Promise<void>;
  clear?: () => Promise<void>;
}

interface NativeBackgroundStatus {
  notificationsGranted?: boolean;
  notificationsPermission?: string;
  backgroundRefreshStatus?: 'available' | 'denied' | 'restricted' | string;
  lastBackgroundRefreshAt?: number | null;
  liveActivitiesEnabled?: boolean;
  serviceRunning?: boolean;
}

interface NativeBackgroundPlugin {
  start?: (options: { intervalMs: number }) => Promise<void>;
  stop?: () => Promise<void>;
  status?: () => Promise<NativeBackgroundStatus>;
  requestNotifications?: () => Promise<NativeBackgroundStatus>;
  openAppSettings?: () => Promise<void>;
  openNotificationSettings?: () => Promise<void>;
  triggerRefreshNow?: () => Promise<{ ok?: boolean; summary?: string }>;
}

interface NativeSyncUpdateItem {
  id: string;
  ts: number;
  kind: 'token' | 'telemetry' | 'command';
  vin?: string;
  token?: string;
  tokenExpiresAt?: number;
  soc?: number | null;
  rangeKm?: number | null;
  locked?: number | null;
  climateOn?: number | null;
  charging?: boolean | null;
  gunConnected?: boolean | null;
  chargingPowerKw?: number | null;
  chargeRemainingMin?: number | null;
  targetSoc?: number | null;
  command?: string;
  ok?: boolean;
  message?: string;
}

interface NativeWidgetPlugin {
  update?: (options: { snapshot: string }) => Promise<void>;
  setVehicleImage?: (options: { vin: string; dataUrl: string }) => Promise<void>;
  clearSending?: () => Promise<void>;
  syncSession?: (options: { payload: string }) => Promise<void>;
  clearSession?: () => Promise<void>;
  drainNativeUpdates?: () => Promise<{ updates?: NativeSyncUpdateItem[] }>;
  syncLiveActivity?: (options: { snapshot: string }) => Promise<void>;
}

interface NativeVoicePlugin {
  speak?: (options: { text: string }) => Promise<void>;
}

interface NativeHapticsPlugin {
  impact?: (options: { style?: 'light' | 'medium' | 'heavy' }) => Promise<void>;
  notification?: (options: { type?: 'success' | 'warning' | 'error' }) => Promise<void>;
  selection?: () => Promise<void>;
}

interface NativeNotificationsPlugin {
  status?: () => Promise<{ granted?: boolean; permission?: string }>;
  requestPermission?: () => Promise<{ granted?: boolean; permission?: string }>;
  scheduleLocal?: (options: {
    id?: string;
    title: string;
    body: string;
    category?: string;
  }) => Promise<void>;
  cancelAll?: () => Promise<void>;
}

interface NativeLocationPlugin {
  renderMapSnapshot?: (options: {
    lat: number;
    lon: number;
    width?: number;
    height?: number;
    mapStyle?: 'standard' | 'satellite' | 'hybrid';
  }) => Promise<{ dataUrl: string }>;
  reverseGeocode?: (options: { lat: number; lon: number }) => Promise<{
    address: string;
    shortAddress: string;
    district: string;
    city: string;
  }>;
  getUserDistance?: (options: {
    lat: number;
    lon: number;
    requestPermission?: boolean;
  }) => Promise<{ distanceMeters: number | null; permission: string }>;
  openNativeMap?: (options: {
    vin: string;
    lat: number;
    lon: number;
    title: string;
    subtitle?: string;
    address?: string;
    updatedLabel?: string;
    speedLabel?: string;
    canHorn?: boolean;
  }) => Promise<void>;
  openDirections?: (options: {
    lat: number;
    lon: number;
    label?: string;
    app: 'apple' | 'google' | 'yandex';
  }) => Promise<void>;
  shareLocation?: (options: {
    lat: number;
    lon: number;
    title?: string;
    address?: string;
  }) => Promise<void>;
  availableMapApps?: () => Promise<{
    apple: boolean;
    google: boolean;
    yandex: boolean;
  }>;
  addListener?: (
    eventName: 'mapAction',
    listener: (data: { action: string; vin?: string }) => void,
  ) => Promise<{ remove: () => Promise<void> }>;
}

interface Window {
  Capacitor?: {
    isNativePlatform?: () => boolean;
    isNative?: boolean;
    Plugins?: {
      MgtExternal?: NativeExternalPlugin;
      MgtLocalDb?: NativeLocalDbPlugin;
      MgtSecureStore?: NativeSecureStorePlugin;
      MgtBackground?: NativeBackgroundPlugin;
      MgtWidget?: NativeWidgetPlugin;
      MgtVoice?: NativeVoicePlugin;
      MgtHaptics?: NativeHapticsPlugin;
      MgtNotifications?: NativeNotificationsPlugin;
      MgtLocation?: NativeLocationPlugin;
    };
  };
  mgtBackgroundTick?: () => void;
  mgtWidgetCommand?: (vin: string, command: string) => Promise<void>;
  mgtVoiceCommand?: (text: string) => Promise<string>;
  mgtVoiceLastResult?: string;
  __mgtPendingVoice?: string;
  mgtHandleBack?: () => boolean;
  mgtOpenRoute?: (path: string) => void;
}
