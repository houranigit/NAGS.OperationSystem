import assert from "node:assert/strict";
import { test } from "node:test";
import { attach } from "../../../src/Host/OperationsSystem.Blazor/OperationsSystem.Blazor.Client/Features/Operations/Components/FlightNumberFields.razor.js";

globalThis.document = { activeElement: null };
globalThis.HTMLInputElement = class {
    constructor(inputMode, maxLength, nextElementSibling = null) {
        Object.assign(this, { inputMode, maxLength, nextElementSibling });
    }
    focus() { document.activeElement = this; }
};

function row() {
    const departure = new HTMLInputElement("numeric", 4);
    const arrival = new HTMLInputElement("numeric", 4, departure);
    const code = new HTMLInputElement("text", 2, arrival);
    let onInput;
    attach({ addEventListener(name, listener) { if (name === "input") onInput = listener; } });
    code.focus();
    return { code, arrival, departure, edit(value, options = {}) {
        const target = document.activeElement;
        target.value = value;
        onInput({ target, inputType: "insertText", ...options });
        return document.activeElement;
    } };
}

test("typing or pasting advances immediately only at two code characters and four arrival digits", () => {
    for (const inputType of ["insertText", "insertFromPaste"]) {
        const { edit, code, arrival, departure } = row();
        assert.equal(edit("5"), code);
        assert.equal(edit("5y", { inputType }), arrival);
        assert.equal(edit("012"), arrival);
        assert.equal(edit("0123", { inputType }), departure);
        assert.equal(arrival.value, "0123");
        assert.equal(edit("0045"), departure);
    }
});

test("invalid or unfinished edits, deletion and disabled destinations keep focus in place", () => {
    const { edit, code, arrival, departure } = row();
    assert.equal(edit("A!"), code);
    assert.equal(edit("RJ", { isComposing: true }), code);
    assert.equal(edit("RJ", { inputType: "deleteContentBackward" }), code);
    arrival.focus();
    assert.equal(edit("A123"), arrival);
    departure.disabled = true;
    assert.equal(edit("0123"), arrival);
});
