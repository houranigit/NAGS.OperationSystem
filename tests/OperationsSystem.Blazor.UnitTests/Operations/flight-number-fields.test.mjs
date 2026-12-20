import assert from "node:assert/strict";
import { test } from "node:test";
import { attach } from "../../../src/Host/OperationsSystem.Blazor/OperationsSystem.Blazor.Client/Features/Operations/Components/FlightNumberFields.razor.js";

globalThis.document = { activeElement: null };
globalThis.HTMLInputElement = class {
    constructor(inputMode, maxLength, nextElementSibling = null) {
        Object.assign(this, { inputMode, maxLength, nextElementSibling, value: "" });
    }
    focus() { document.activeElement = this; }
};

function row() {
    const departure = new HTMLInputElement("numeric", 4);
    const arrival = new HTMLInputElement("numeric", 4, departure);
    const code = new HTMLInputElement("text", 2, arrival);
    const handlers = {};
    attach({ addEventListener(name, listener) { handlers[name] = listener; } });
    code.focus();
    function edit(value, options = {}) {
        const target = document.activeElement;
        target.value = value;
        handlers.input({ target, inputType: "insertText", stopPropagation() {}, ...options });
        return document.activeElement;
    }
    function insert(text, paste = false, start = 0, end = start) {
        const target = document.activeElement;
        target.selectionStart = start;
        target.selectionEnd = end;
        let blocked = false;
        const event = { target, preventDefault() { blocked = true; } };
        if (paste) handlers.paste({ ...event, clipboardData: { getData: () => text } });
        else handlers.beforeinput({ ...event, data: text, inputType: "insertText" });
        return !blocked;
    }
    return { code, arrival, departure, edit, insert, handlers };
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

test("both number fields reject non-digits and overlong pastes before the browser truncates them", () => {
    const { code, arrival, departure, edit, insert } = row();
    assert.ok(insert("R"));
    assert.ok(insert("5y", true));
    assert.equal(document.activeElement, code);
    for (const field of [arrival, departure]) {
        field.focus();
        edit("012");
        for (const text of ["a", " ", "/", "+", ".", "١", "４", "0A12", "1234X", "12345", "123\n"]) {
            assert.equal(insert(text, false, 0, 3), false, text);
            assert.equal(insert(text, true, 0, 3), false, text);
        }
        assert.equal(insert("34", true, 3), false);
        assert.ok(insert("34", true, 2, 3));
        assert.ok(insert("0001", true, 0, 3));
        assert.equal(field.value, "012");
        assert.equal(document.activeElement, field);
    }
});

test("an uncancellable invalid edit restores the previous digits and does not reach Blazor", () => {
    const { arrival, edit, handlers } = row();
    arrival.value = "007";
    arrival.focus();
    handlers.focusin({ target: arrival });
    let stopped = false;
    assert.equal(edit("00A7", { stopPropagation() { stopped = true; } }), arrival);
    assert.ok(stopped);
    assert.equal(arrival.value, "007");
    assert.equal(edit("", { inputType: "deleteContentBackward" }), arrival);
    edit("abc");
    assert.equal(arrival.value, "");
});
