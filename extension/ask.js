// Gist's shortcut: both ⌘ and both ⌥ keys at once. Gist then copies, as ⌘C does. If nothing is selected, the copy is the page itself, the
// same as a drag would take along. It takes a moment to put together, so the first answer is "wait", and Gist asks again.
// `make`: the pairs of type and value. `prepare`: loads what is still missing. Without the keys, copying stays as it was.
var gistAsk = (make, prepare) => {
  const KEYS = ['MetaLeft', 'MetaRight', 'AltLeft', 'AltRight'], LONGEST = 15_000, held = new Set();
  let asked = 0, ready, answer;
  const selected = () => {
    let box = document.activeElement;
    while (box?.shadowRoot?.activeElement) box = box.shadowRoot.activeElement;
    if (/^(input|textarea)$/i.test(box?.localName ?? '')) try { if (box.selectionStart !== box.selectionEnd) return true; } catch { /* a box without text */ }
    const now = getSelection();
    return Boolean(now?.rangeCount && !now.isCollapsed && (now.toString().trim() || now.getRangeAt(0).cloneContents().querySelector('img')));
  };
  addEventListener('keydown', event => {
    if (!KEYS.includes(event.code)) return;
    if (!event.repeat) held.add(event.code);
    if (held.size < KEYS.length) return;
    held.clear();
    asked = Date.now(); answer = null;
    ready = selected() ? null : Promise.resolve().then(prepare).catch(() => {});
  }, true);
  addEventListener('keyup', event => held.delete(event.code), true);
  addEventListener('blur', () => held.clear());
  addEventListener('copy', event => {
    if (!ready || Date.now() - asked > LONGEST || selected()) return;
    event.preventDefault(); event.stopImmediatePropagation();
    const give = pairs => { for (const [type, value] of pairs) event.clipboardData.setData(type, value); };
    if (answer) { give(answer); ready = answer = null; return; }
    give([['application/x-gist-wait', '1'], ['application/x-gist-title', document.title], ['text/plain', location.href]]);
    if (answer === undefined) return;   // being made
    answer = undefined;
    const turn = asked;
    ready.then(() => setTimeout(() => { if (turn === asked) answer = make(); }));   // after this copy has reached Gist
  }, true);
};
