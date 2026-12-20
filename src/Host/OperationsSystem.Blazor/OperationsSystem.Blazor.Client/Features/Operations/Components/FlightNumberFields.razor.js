// Keep focus changes local so the next keystroke never waits for a Blazor Server round trip.
export function attach(fields) {
    fields?.addEventListener("input", advance);
}

function advance(event) {
    const input = event.target;
    if (!(input instanceof HTMLInputElement) || input !== document.activeElement ||
        input.disabled || input.readOnly || event.isComposing || event.inputType?.startsWith("delete") ||
        input.value.length !== input.maxLength) {
        return;
    }

    const valid = input.inputMode === "numeric" ? /^[0-9]+$/ : /^[A-Za-z0-9]+$/;
    const next = input.nextElementSibling;
    if (valid.test(input.value) && next instanceof HTMLInputElement && !next.disabled && !next.readOnly) {
        next.focus();
    }
}
