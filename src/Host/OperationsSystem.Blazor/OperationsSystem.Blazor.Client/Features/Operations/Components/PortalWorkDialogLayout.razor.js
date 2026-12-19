const mediaQuery = "(max-width: 700px) and (pointer: coarse), (max-width: 1000px) and (max-height: 500px) and (orientation: landscape) and (pointer: coarse)";
const observers = new WeakMap();

export function observeViewport(editor) {
  if (!editor?.isConnected || observers.has(editor)) return;

  const wrapper = editor.closest(".rz-dialog-wrapper");
  const viewport = window.visualViewport;
  if (!wrapper || !viewport) return;

  // On iPhone the keyboard shrinks the visible viewport without shrinking the CSS layout viewport.
  const phone = window.matchMedia(mediaQuery);
  let frame = 0;
  let listening = false;

  function clearViewport() {
    wrapper.style.removeProperty("--portal-work-viewport-height");
    wrapper.style.removeProperty("--portal-work-viewport-top");
  }

  function fitViewport() {
    frame = 0;
    if (viewport.scale !== 1 || viewport.height <= 0) {
      clearViewport();
      return;
    }

    wrapper.style.setProperty("--portal-work-viewport-height", `${viewport.height}px`);
    wrapper.style.setProperty("--portal-work-viewport-top", `${viewport.offsetTop}px`);
  }

  function schedule() {
    if (!frame) frame = requestAnimationFrame(fitViewport);
  }

  function stopListening() {
    if (!listening) return;
    listening = false;
    viewport.removeEventListener("resize", schedule);
    viewport.removeEventListener("scroll", schedule);
    cancelAnimationFrame(frame);
    frame = 0;
    clearViewport();
  }

  // Next, validation and a new RTR can activate a tab beyond the visible strip.
  function revealStep() {
    const active = editor.querySelector('.portal-step button[aria-current="step"]');
    if (!active || !phone.matches) return;
    active.scrollIntoView({ block: "nearest", inline: "nearest" });
  }

  const stepChanges = new MutationObserver(revealStep);

  function updateMode() {
    if (!phone.matches) {
      stepChanges.disconnect();
      stopListening();
    } else if (!listening) {
      listening = true;
      stepChanges.observe(editor, { subtree: true, attributes: true, attributeFilter: ["aria-current"] });
      revealStep();
      viewport.addEventListener("resize", schedule);
      viewport.addEventListener("scroll", schedule);
      schedule();
    }
  }

  const removal = new MutationObserver(() => {
    if (!editor.isConnected) unobserveViewport(editor);
  });
  removal.observe(wrapper.parentNode, { childList: true });
  phone.addEventListener("change", updateMode);
  observers.set(editor, () => {
    stopListening();
    phone.removeEventListener("change", updateMode);
    removal.disconnect();
    stepChanges.disconnect();
  });
  updateMode();
}

export function unobserveViewport(editor) {
  if (editor && observers.has(editor)) {
    observers.get(editor)();
    observers.delete(editor);
  }
}
