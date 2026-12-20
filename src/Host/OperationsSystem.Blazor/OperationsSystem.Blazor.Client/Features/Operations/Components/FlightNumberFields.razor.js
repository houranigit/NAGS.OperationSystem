const lastNumber = new WeakMap();

export function attach(fields) {
    if (!fields) return;
    fields.addEventListener("focusin", rememberNumber);
    fields.addEventListener("paste", checkInsertion);
    fields.addEventListener("beforeinput", checkInsertion);
    fields.addEventListener("input", handleInput);
}

function isNumber(input) {
    return input instanceof HTMLInputElement && input.inputMode === "numeric";
}

function rememberNumber({ target }) {
    if (isNumber(target) && !/\D/.test(target.value) && target.value.length <= target.maxLength) {
        lastNumber.set(target, target.value);
    }
}

function checkInsertion(event) {
    const input = event.target;
    if (!isNumber(input) || event.inputType?.startsWith("delete")) return;

    // Inspect the whole paste before maxlength can silently truncate it to a different flight number.
    const text = event.clipboardData?.getData("text/plain") ?? event.dataTransfer?.getData("text/plain") ?? event.data;
    if (text == null) return;
    const selected = input.selectionEnd - input.selectionStart;
    if (/\D/.test(text) || input.value.length - selected + text.length > input.maxLength) {
        event.preventDefault();
    }
}

function handleInput(event) {
    const input = event.target;
    if (!(input instanceof HTMLInputElement) || input.disabled || input.readOnly) return;

    // Some keyboards and autofill can bypass a cancellable beforeinput.
    if (isNumber(input)) {
        if (/\D/.test(input.value) || input.value.length > input.maxLength) {
            input.value = lastNumber.get(input) ?? "";
            event.stopPropagation();
            return;
        }
        lastNumber.set(input, input.value);
    }

    // Move focus locally so the next keystroke doesn't wait for a server round trip.
    if (input !== document.activeElement || event.isComposing || event.inputType?.startsWith("delete") ||
        input.value.length !== input.maxLength || !/^[A-Za-z0-9]+$/.test(input.value)) return;

    const next = input.nextElementSibling;
    if (next instanceof HTMLInputElement && !next.disabled && !next.readOnly) {
        next.focus();
    }
}
