const bindings = new WeakMap();

export function attach(zone) {
    detach(zone);
    const controller = new AbortController();
    bindings.set(zone, controller);
    const options = { signal: controller.signal };
    const getInput = () => zone.querySelector('input[type="file"]');
    const canDrop = event => event.dataTransfer?.types.includes("Files") && getInput()?.disabled === false;
    let dragDepth = 0;

    zone.addEventListener("dragenter", event => {
        if (!event.dataTransfer?.types.includes("Files")) return;

        event.preventDefault();
        dragDepth++;
        zone.classList.toggle("is-dragging", canDrop(event));
    }, options);

    zone.addEventListener("dragover", event => {
        event.preventDefault();
        if (!event.dataTransfer) return;

        const active = canDrop(event);
        event.dataTransfer.dropEffect = active ? "copy" : "none";
        zone.classList.toggle("is-dragging", active);
    }, options);

    zone.addEventListener("dragleave", () => {
        dragDepth = Math.max(0, dragDepth - 1);
        if (dragDepth === 0) zone.classList.remove("is-dragging");
    }, options);

    zone.addEventListener("drop", event => {
        event.preventDefault();
        dragDepth = 0;
        zone.classList.remove("is-dragging");
        const input = getInput();
        if (!input || input.disabled || !event.dataTransfer?.types.includes("Files")) return;

        const files = event.dataTransfer.files;
        if (files.length === 1) {
            input.files = files;
        } else {
            // Clearing the single-file input makes Blazor report an invalid count instead of
            // letting the browser select just one file from a multi-file drop.
            input.value = "";
        }
        input.dispatchEvent(new Event("change", { bubbles: true }));
    }, options);
}

export function detach(zone) {
    bindings.get(zone)?.abort();
    bindings.delete(zone);
    zone?.classList.remove("is-dragging");
}
