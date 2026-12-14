window.operationsSystem = window.operationsSystem || {};

window.operationsSystem.dom = {
  setDirection(direction, language) {
    const root = document.documentElement;
    root.setAttribute("dir", direction === "rtl" ? "rtl" : "ltr");
    root.setAttribute("lang", language || "en");
  },
};

window.operationsSystem.storage = {
  get(key) {
    try {
      return localStorage.getItem(key);
    } catch {
      return null;
    }
  },
  set(key, value) {
    try {
      localStorage.setItem(key, value);
    } catch {
      // Storage may be unavailable (private mode/quota); persistence is best-effort.
    }
  },
  remove(key) {
    try {
      localStorage.removeItem(key);
    } catch {
      // Ignore — see set().
    }
  },
};

window.operationsSystem.timeZone = {
  get() {
    let id = null;
    try {
      id = Intl.DateTimeFormat().resolvedOptions().timeZone || null;
    } catch {
      // Older browsers may expose only the current numeric offset.
    }

    return {
      id,
      // JavaScript reports minutes west of UTC; the .NET fallback expects minutes east.
      offsetMinutes: -new Date().getTimezoneOffset(),
    };
  },
};

function operationsFileForm(bytes, fileName, contentType, fields) {
  const data = new FormData();
  data.append("file", new Blob([bytes], { type: contentType }), fileName);
  if (fields) {
    Object.entries(fields).forEach(([key, value]) => {
      if (value !== null && value !== undefined) data.append(key, value);
    });
  }
  return data;
}

window.operationsSystem.api = {
  async request(method, path, body, accessToken, language, ifMatch, streamResponse) {
    const execute = async () => {
      const headers = {
        Accept: "application/json",
        "Accept-Language": language || "en",
      };

      const options = {
        method,
        headers,
        credentials: "include",
      };

      if (accessToken) {
        headers.Authorization = `Bearer ${accessToken}`;
      }

      if (ifMatch) {
        headers["If-Match"] = ifMatch;
      }

      if (body !== null && body !== undefined) {
        headers["Content-Type"] = "application/json";
        options.body = JSON.stringify(body);
      }

      let response;
      try {
        response = await fetch(`/api/v1${path}`, options);
      } catch (error) {
        // A failed fetch has no HTTP response. Keep sign-in and session restoration
        // usable without sending browser exception details to the login form.
        if (error instanceof TypeError && (path === "/identity/me" || path.startsWith("/identity/auth/"))) {
          throw new Error(JSON.stringify({ status: 0, body: "" }));
        }
        throw error;
      }
      if (!response.ok) {
        const text = await response.text();
        throw new Error(JSON.stringify({
          status: response.status,
          body: streamResponse ? text.slice(0, 8192) : text,
          requestId: response.headers.get("X-Request-ID"),
          retryAfter: response.headers.get("Retry-After"),
        }));
      }

      return streamResponse ? response.blob() : response.text();
    };

    // Refresh tokens are single-use and the cookie jar is shared by every tab. Serialize refresh
    // fetches across the origin so each waiting tab reads the successor cookie produced by the tab
    // ahead of it. The server's consumed-token response remains the fallback for browsers without
    // Web Locks support or requests issued outside this portal client.
    if (method === "POST" &&
        path === "/identity/auth/refresh" &&
        navigator.locks?.request) {
      return await navigator.locks.request(
        "operations-system-refresh-token",
        execute);
    }

    return await execute();
  },

  async uploadFile(path, bytes, fileName, contentType, accessToken, language, ifMatch, fields, streamValidationResult) {
    const headers = { Accept: "application/json", "Accept-Language": language || "en" };
    if (accessToken) headers.Authorization = `Bearer ${accessToken}`;
    if (ifMatch) headers["If-Match"] = ifMatch;
    const body = operationsFileForm(bytes, fileName, contentType, fields);
    const response = await fetch(`/api/v1${path}`, { method: "POST", headers, body, credentials: "include" });
    if (streamValidationResult && (response.ok || response.status === 422)) {
      return response.blob();
    }

    const text = await response.text();
    if (!response.ok) {
      throw new Error(JSON.stringify({ status: response.status, body: streamValidationResult ? text.slice(0, 8192) : text }));
    }
    return text;
  },

  async uploadFileForDownload(path, bytes, fileName, contentType, fallbackFileName, accessToken, language, fields) {
    const body = operationsFileForm(bytes, fileName, contentType, fields);
    await window.operationsSystem.api.downloadFile(path, fallbackFileName, accessToken, language, body);
  },

  async requestFile(path, accessToken, language) {
    const headers = { Accept: "image/*", "Accept-Language": language || "en" };
    if (accessToken) headers.Authorization = `Bearer ${accessToken}`;
    const response = await fetch(`/api/v1${path}`, { headers, credentials: "include" });
    if (!response.ok) {
      const text = await response.text();
      throw new Error(JSON.stringify({ status: response.status, body: text }));
    }
    const blob = await response.blob();
    const base64 = await new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onload = () => resolve(reader.result.split(",")[1]);
      reader.onerror = reject;
      reader.readAsDataURL(blob);
    });
    return { base64, contentType: blob.type || "application/octet-stream" };
  },

  async requestFilePreviewUrl(path, accessToken, language) {
    const headers = { Accept: "image/png, image/jpeg, image/webp, application/pdf, audio/*", "Accept-Language": language || "en" };
    if (accessToken) headers.Authorization = `Bearer ${accessToken}`;

    const response = await fetch(`/api/v1${path}`, { headers, credentials: "include", redirect: "error" });
    if (!response.ok) {
      const text = await response.text();
      throw new Error(JSON.stringify({ status: response.status, body: text }));
    }

    const blob = await response.blob();
    const contentType = blob.type.split(";", 1)[0].trim().toLowerCase();
    const previewableTypes = [
      "image/png", "image/jpeg", "image/webp", "application/pdf",
      "audio/mp4", "audio/m4a", "audio/mpeg", "audio/mp3", "audio/ogg", "audio/webm",
    ];
    if (blob.size === 0 || !previewableTypes.includes(contentType)) {
      throw new Error("The attachment could not be previewed.");
    }

    return URL.createObjectURL(blob.slice(0, blob.size, contentType));
  },

  async downloadFile(path, fallbackFileName, accessToken, language, uploadBody) {
    const headers = { Accept: "*/*", "Accept-Language": language || "en" };
    if (accessToken) headers.Authorization = `Bearer ${accessToken}`;

    const response = await fetch(`/api/v1${path}`, {
      method: uploadBody ? "POST" : "GET", body: uploadBody, headers, credentials: "include"
    });
    if (!response.ok) {
      const text = await response.text();
      throw new Error(JSON.stringify({ status: response.status, body: uploadBody ? text.slice(0, 8192) : text }));
    }

    const safeFileName = (value) => {
      const finalSegment = (value || "").split(/[\\/]/).pop() || "";
      return finalSegment.replace(/[\u0000-\u001f\u007f]/g, "").trim();
    };

    const fileNameFromDisposition = (contentDisposition) => {
      if (!contentDisposition) return null;

      const extended = contentDisposition.match(/filename\*\s*=\s*([^;]+)/i);
      if (extended) {
        const raw = extended[1].trim().replace(/^"(.*)"$/, "$1");
        const encoded = raw.match(/^[^']*'[^']*'(.*)$/)?.[1] || raw;
        try {
          return decodeURIComponent(encoded);
        } catch {
          return encoded;
        }
      }

      const standard = contentDisposition.match(/filename\s*=\s*(?:"((?:\\.|[^"])*)"|([^;]+))/i);
      if (!standard) return null;
      return standard[1] ? standard[1].replace(/\\(.)/g, "$1") : standard[2].trim();
    };

    const responseFileName = fileNameFromDisposition(response.headers.get("Content-Disposition"));
    const fileName = safeFileName(responseFileName) || safeFileName(fallbackFileName) || "download";
    const blob = await response.blob();
    const objectUrl = URL.createObjectURL(blob);
    const anchor = document.createElement("a");

    try {
      anchor.href = objectUrl;
      anchor.download = fileName;
      anchor.style.display = "none";
      document.body.appendChild(anchor);
      anchor.click();
    } finally {
      anchor.remove();
      // Keep the blob alive long enough for slower browsers to begin consuming the download.
      window.setTimeout(() => URL.revokeObjectURL(objectUrl), 60_000);
    }
  },
};
