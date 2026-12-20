// Both keys represent the same station-local work boundary. Keep the clipboard format
// independent of the shorter date and time shown on each key.
document.addEventListener("copy", event => {
    const period = event.target.closest?.("button.time-key")?.closest("[data-period]");
    if (!period || !event.clipboardData || !window.getSelection()?.isCollapsed) return;
    event.clipboardData.setData("text/plain", period.dataset.period);
    event.preventDefault();
});

document.addEventListener("paste", event => {
    const period = event.target.closest?.("button.time-key")?.closest("[data-period]");
    const input = period?.querySelector('input[type="hidden"]');
    if (!input || !event.clipboardData) return;
    event.preventDefault();
    input.value = event.clipboardData.getData("text/plain");
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.value = "";
});
