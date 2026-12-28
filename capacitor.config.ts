import type { CapacitorConfig } from '@capacitor/cli';

const config: CapacitorConfig = {
  appId: 'com.mgtakip.app',
  appName: 'MG Takip',
  webDir: 'www',
  server: {
    // Local assets are served under capacitor://mgtakip.online while API calls
    // route through CapacitorHttp (native URLSession) without CORS restrictions.
    hostname: 'mgtakip.online',
    iosScheme: 'capacitor',
  },
  plugins: {
    CapacitorHttp: {
      enabled: true,
    },
  },
  ios: {
    contentInset: 'never',
    backgroundColor: '#070a0f',
    allowsLinkPreview: false,
    preferredContentMode: 'mobile',
    scrollEnabled: true,
  },
};

export default config;
