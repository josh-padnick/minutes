// Passes each call page's reports to Minutes on this Mac.
chrome.runtime.onConnect.addListener((page) => {
  let app;
  try { app = chrome.runtime.connectNative("com.joshpadnick.minutes"); } catch { page.disconnect(); return; }
  app.onDisconnect.addListener(() => { void chrome.runtime.lastError; app = null; page.disconnect(); });
  page.onMessage.addListener((report) => app?.postMessage(report));
  page.onDisconnect.addListener(() => app?.disconnect());
});

// Calls that were already open when the extension was added or updated.
chrome.runtime.onInstalled.addListener(async () => {
  for (const tab of await chrome.tabs.query({ url: ["https://meet.google.com/*", "https://app.zoom.us/wc/*"] })) {
    chrome.scripting.executeScript({ target: { tabId: tab.id, allFrames: true }, files: ["names.js"] }).catch(() => {});
  }
});
