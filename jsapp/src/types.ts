/**
 * types.ts — shared contracts of the AltNative app bundle.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 */

/** Raw host functions injected by alt_jni.c (wrapped into altHost by the glue). */
export interface AltRawHost {
  httpFetch(url: string, optionsJson: string): Promise<AltFetchResponse>;
  now(): number;
  log(message: string): void;
  patch(json: string): void;
  event(name: string, payloadJson: string | null): void;
  storageGet(key: string): string | undefined;
  storageSet(key: string, value: string): void;
  storageDelete(key: string): void;
  storageKeys(prefix: string): string[];
  isCapabilityGranted(name: string): boolean;
  capabilitiesJson: string;
  encodeUtf8(text: string): ArrayBuffer;
  decodeUtf8(buffer: ArrayBuffer): string;
}

/** Friendly host surface (AltQuickJsHost.HOST_GLUE_JS in the Kotlin shell). */
export interface AltHost {
  capabilities: string[];
  isCapabilityGranted(name: string): boolean;
  now(): number;
  log(message: string): void;
  patch(json: string): void;
  event(name: string, payloadJson: string | null): void;
  /** Promise-resolution + JSON.stringify of options happen in the glue. */
  httpFetch(url: string, options?: Record<string, unknown>): Promise<AltFetchResponse>;
  decodeUtf8(buffer: ArrayBuffer): string;
  encodeUtf8(text: string): ArrayBuffer;
  storageGet(key: string): string | undefined;
  storageSet(key: string, value: string): void;
  storageDelete(key: string): void;
  storageKeys(prefix: string): string[];
}

/** One UI event produced by the native runtime (AltViewRuntime). */
export interface AltEvent {
  target: string;
  type: 'press' | 'longPress' | 'change' | 'submit' | 'focus' | 'blur';
  value?: string | null;
}

/** NativeDOM ViewNode JSON (see AltViewRuntime.kt for the applier contract). */
export interface ViewNode {
  type: 'text' | 'button' | 'input' | 'image' | 'scroll' | 'list' | 'view';
  props?: Record<string, unknown>;
  children?: ViewNode[];
}

/** altHost.httpFetch resolution shape (Kotlin HttpURLConnection transport). */
export interface AltFetchResponse {
  status: number;
  statusText: string | null;
  headers: Record<string, string[]>;
  body: ArrayBuffer;
  bodyText: string | null;
  finalUrl: string;
  redirected: boolean;
}

/** The documented shell contract for this bundle (MainActivity evaluates it). */
export interface AltAppContract {
  mount(host: AltHost): void;
  onEvent(json: string): void;
  navigate(url: string): void;
  openApp(name: string): void;
}
