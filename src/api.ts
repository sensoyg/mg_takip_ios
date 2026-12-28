import { CapacitorHttp } from '@capacitor/core';

export const SERVER_URL = (
  (import.meta.env.VITE_MGT_SERVER as string | undefined) ?? 'https://mgtakip.online'
).replace(/\/+$/, '');

export class ApiError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message);
  }
}

/** Every server call uses the native CapacitorHttp bridge (URLSession on iOS). */
export async function requestJson<T>(
  path: string,
  options: { method?: string; headers?: Record<string, string>; body?: unknown } = {},
): Promise<{ ok: boolean; status: number; data: T }> {
  const headers: Record<string, string> = { ...(options.headers ?? {}) };
  if (
    options.body !== undefined &&
    !Object.keys(headers).some((key) => key.toLowerCase() === 'content-type')
  ) {
    headers['content-type'] = 'application/json';
  }
  let response: { status: number; data: unknown };
  try {
    response = await CapacitorHttp.request({
      url: `${SERVER_URL}${path}`,
      method: options.method ?? 'GET',
      headers,
      data: options.body,
      responseType: 'json',
    });
  } catch {
    throw new ApiError('Sunucuya bağlanılamadı. İnternetinizi kontrol edin.', 0);
  }
  let data = response.data;
  if (typeof data === 'string') {
    try {
      data = JSON.parse(data);
    } catch {
      data = {};
    }
  }
  if (!data || typeof data !== 'object') data = {};
  const ok = response.status >= 200 && response.status < 300;
  return { ok, status: response.status, data: data as T };
}

/** Authenticated mobile request. */
export async function requestAuthorized<T>(
  path: string,
  options: { method?: string; headers?: Record<string, string>; body?: unknown },
  token: string,
): Promise<{ ok: boolean; status: number; data: T }> {
  const headers = { ...(options.headers ?? {}), authorization: `Bearer ${token}` };
  return requestJson<T>(path, { ...options, headers });
}

export async function loginApi(
  email: string,
  password: string,
): Promise<{
  token: string;
  email: string;
  userId: string;
  isAdmin: boolean;
  frozen: boolean;
}> {
  const response = await requestJson<{
    ok?: boolean;
    token?: string;
    email?: string;
    userId?: string;
    isAdmin?: boolean;
    frozen?: boolean;
    error?: string;
  }>('/api/mobile/login', {
    method: 'POST',
    body: { email, password, name: 'MG Takip iOS' },
  });
  const data = response.data;
  if (!response.ok || !data.ok || !data.token) {
    if (data.error === 'invalid_credentials') {
      throw new ApiError('E-posta veya şifre hatalı.', response.status);
    }
    if (data.error === 'pending_approval') {
      throw new ApiError('Hesabınız yönetici onayı bekliyor.', response.status);
    }
    if (data.error === 'too_many_attempts') {
      throw new ApiError('Çok fazla deneme yapıldı. Biraz bekleyip tekrar deneyin.', response.status);
    }
    throw new ApiError('Giriş yapılamadı.', response.status);
  }
  return {
    token: data.token,
    email: data.email ?? email,
    userId: data.userId ?? '',
    isAdmin: Boolean(data.isAdmin),
    frozen: Boolean(data.frozen),
  };
}

export async function registerApi(
  email: string,
  password: string,
  confirm: string,
): Promise<{
  pending: boolean;
  token?: string;
  email: string;
  userId?: string;
  isAdmin?: boolean;
  frozen?: boolean;
}> {
  const response = await requestJson<{
    ok?: boolean;
    pending?: boolean;
    token?: string;
    email?: string;
    userId?: string;
    isAdmin?: boolean;
    frozen?: boolean;
    error?: string;
    message?: string;
  }>('/api/mobile/register', {
    method: 'POST',
    body: { email, password, confirm, name: 'MG Takip iOS' },
  });
  const data = response.data;
  if (!response.ok || !data.ok) {
    if (data.error === 'registration_closed') {
      throw new ApiError('Yeni kayıtlar şu an kapalı.', response.status);
    }
    if (data.error === 'password_mismatch') {
      throw new ApiError('Şifreler eşleşmiyor.', response.status);
    }
    if (data.error === 'too_many_attempts') {
      throw new ApiError('Çok fazla deneme yapıldı. Biraz bekleyip tekrar deneyin.', response.status);
    }
    throw new ApiError(data.message || 'Kayıt yapılamadı.', response.status);
  }
  if (!data.pending && !data.token) {
    throw new ApiError('Kayıt tamamlanamadı.', response.status);
  }
  return {
    pending: Boolean(data.pending),
    token: data.token,
    email: data.email ?? email,
    userId: data.userId,
    isAdmin: Boolean(data.isAdmin),
    frozen: Boolean(data.frozen),
  };
}

export async function callAction(
  token: string,
  action: string,
  formData: FormData,
): Promise<{ ok: boolean; error?: string; message?: string; token?: string; email?: string }> {
  const payload: Record<string, string> = {};
  formData.forEach((value, key) => {
    if (typeof value !== 'string') return;
    const existing = payload[key];
    payload[key] = existing === undefined ? value : `${existing},${value}`;
  });
  const response = await requestAuthorized<{
    ok?: boolean;
    error?: string;
    message?: string;
    token?: string;
    email?: string;
  }>(
    '/api/mobile/action',
    {
      method: 'POST',
      body: { action, payload },
    },
    token,
  );
  const data = response.data;
  if (!response.ok || !data.ok) {
    throw new ApiError(data.message || data.error || 'İşlem yapılamadı.', response.status);
  }
  return { ...data, ok: true };
}
