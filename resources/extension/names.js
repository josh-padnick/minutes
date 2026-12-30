// Watches a Google Meet or Zoom web call and reports who is on it and who is talking. The same file runs in
// the Chrome extension and in the window Minutes opens for a guest. It reads names and speaking markers only:
// no audio, no video, no chat.
(() => {
  if (window.__minutesNames) return;
  window.__minutesNames = true;

  const clean = (text) => (text || "").replace(/\s+/g, " ").trim();
  const visible = (node) => !!node && node.getClientRects().length > 0;
  const unique = (list) => [...new Set(list.filter(Boolean))];
  const pageSays = (pattern) => pattern.exec(document.body?.innerText || "")?.[0];

  // Google Meet. Its class names change often, so nothing here depends on them: people are the elements with
  // a participant id, and whoever's sound marker is animating is talking.
  const meet = {
    tiles: () => [...document.querySelectorAll("[data-participant-id]")].filter((t) => !t.parentElement?.closest("[data-participant-id]")),

    name(tile) {
      const given = clean(tile.querySelector("[data-self-name]")?.getAttribute("data-self-name"));
      if (given) return given;
      const texts = [...tile.querySelectorAll(".notranslate, span, div")].filter(
        (n) => n.childElementCount === 0 && !n.closest("button, [role=button], [role=menu], [role=tooltip], [role=alert], i, svg, [aria-hidden=true]")
      );
      // Icon fonts spell their glyph's name in the text, such as "mic_off".
      const usable = texts.filter((n) => { const t = clean(n.textContent); return t.length > 0 && t.length < 80 && !/^[a-z]+(_[a-z0-9]+)+$/.test(t); });
      const best = usable.find((n) => n.classList.contains("notranslate")) || usable[0];
      return clean(best?.textContent);
    },

    isMe: (tile) => !!tile.querySelector("[data-self-name]") || [...tile.querySelectorAll("span, div")].some((n) => n.childElementCount === 0 && clean(n.textContent) === "You"),

    look() {
      const people = [], talking = [];
      let me;
      for (const tile of meet.tiles()) {
        const name = meet.name(tile);
        if (!name) continue;
        if (meet.isMe(tile)) { me = name; continue; }
        people.push(name);
        if (pulses(tile) >= 3) talking.push(name);
      }
      return { people, talking: unique([...talking, meet.captioned()]).filter((n) => n !== me && n !== "You"), me };
    },

    // With captions on, Meet writes the speaker's name beside the words.
    captioned() {
      const region = document.querySelector('[role="region"][aria-label="Captions"]');
      const last = region && [...region.children].filter((n) => n.querySelector("img")).at(-1);
      if (!last) return;
      const text = last.textContent;
      if (text !== meet.lastCaption) { meet.lastCaption = text; meet.captionAt = Date.now(); }
      if (Date.now() - meet.captionAt > 900) return;
      return clean([...last.querySelectorAll("span, div")].find((n) => n.childElementCount === 0 && clean(n.textContent))?.textContent);
    },

    stage() {
      if (document.querySelector('button[aria-label="Leave call"], [role=button][aria-label="Leave call"]')) return "in";
      if (pageSays(/denied your request|can.t join this video call|no one responded to your request/i)) return "refused";
      if (pageSays(/you left the meeting|you.ve left the|removed from the meeting|the call (has )?ended/i)) return "out";
      if (pageSays(/asking to be let in|you.ll join the call when|please wait until/i)) return "waiting";
      return "before";
    },

    nameField: () => document.querySelector('input[type=text][aria-label="Your name"], input[type=text][aria-label="Enter your name"]'),
  };

  // Zoom on the web. The big tile, or the outlined one in the strip, follows whoever is talking.
  const ACTIVE = '.speaker-active-container__video-frame, .speaker-bar-container__video-frame--active, [class*="single-"][class*="-container__video-frame"]';
  const zoom = {
    read: (footer) => clean(footer.querySelector("span")?.textContent || footer.textContent).replace(/\s*\((?:host|co-host|me|guest|,|\s)+\)$/i, ""),

    look() {
      const footers = [...document.querySelectorAll(".video-avatar__avatar-footer")];
      const active = footers.filter((f) => f.closest(ACTIVE)).map(zoom.read);
      return { people: unique(footers.map(zoom.read)), talking: unique(active), me: window.__minutesGuest };
    },

    stage() {
      if (document.querySelector('.video-avatar__avatar, .meeting-client-inner, [aria-label="Leave"]')) return "in";
      if (pageSays(/meeting link is invalid|unable to join|has been removed|not allowed to join|host.*(removed|denied)/i)) return "refused";
      if (pageSays(/meeting has (been )?ended|meeting is over|you have left/i)) return "out";
      if (pageSays(/will let you in|waiting for the host|waiting room|please wait/i)) return "waiting";
      return "before";
    },

    nameField: () => document.querySelector("#input-for-name"),
  };

  // Counts how often something small inside a tile redraws, which is what a sound marker does during speech.
  const beats = new WeakMap();
  const pulses = (tile) => (beats.get(tile) || []).filter((t) => Date.now() - t < 700).length;
  const watchBeats = () => new MutationObserver((changes) => {
    const now = Date.now();
    for (const { target } of changes) {
      const tile = target.closest?.("[data-participant-id]");
      if (!tile || tile === target || target.closest("button, [role=button]")) continue;
      const box = target.getBoundingClientRect();
      if (box.width === 0 || box.width > 72 || box.height > 72) continue;
      const list = (beats.get(tile) || []).filter((t) => now - t < 700);
      list.push(now);
      beats.set(tile, list);
    }
  }).observe(document, { subtree: true, attributes: true, attributeFilter: ["class", "style"] });

  const call = (window.__minutesSite || location.hostname) === "meet.google.com" ? meet : zoom;
  if (call === meet) watchBeats();

  // Only in the guest's window: fill in its name and turn down the microphone and camera. Joining is left to
  // the person at the keyboard.
  const prepareGuest = () => {
    const field = call.nameField();
    if (field && !field.value) {
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(field, window.__minutesGuest);
      field.dispatchEvent(new Event("input", { bubbles: true }));
    }
    for (const n of document.querySelectorAll("span, button")) {
      if (n.childElementCount === 0 && /^continue without microphone/i.test(clean(n.textContent)) && visible(n)) n.click();
    }
  };

  let port, sent = "", sentAt = 0;
  const report = (state) => {
    const text = JSON.stringify(state);
    // Repeat unchanged news once a second, so Minutes can tell a quiet room from a closed tab.
    if (text === sent && Date.now() - sentAt < 1000) return;
    if (window.__minutesReport) {
      window.__minutesReport(text);
    } else if (globalThis.chrome?.runtime?.id) {
      try {
        port ||= chrome.runtime.connect();
        port.onDisconnect.addListener(() => (port = null));
        port.postMessage(state);
      } catch { port = null; return; }
    } else return;
    sent = text;
    sentAt = Date.now();
  };

  setInterval(() => {
    const stage = call.stage();
    if (stage === "before" && window.__minutesGuest) prepareGuest();
    // Zoom draws the call inside a frame; pages with nothing to say stay quiet so they don't talk over it.
    if (stage === "before" && window !== window.top) return;
    if (stage !== "in" && !window.__minutesGuest) return;
    report({ stage, ...(stage === "in" ? call.look() : { people: [], talking: [] }) });
  }, 300);
})();
