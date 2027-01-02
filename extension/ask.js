// Gist's shortcut: both ⌘ and both ⌥ keys at once. Gist then copies, as ⌘C does. If nothing is selected, the copy is the page itself, the
// same as a drag would take along. It takes a moment to put together, so the first answer is "wait", and Gist asks again.
// `make`: the pairs of type and value. `prepare`: loads what is still missing. Without the keys, copying stays as it was.
// How many of the answers to a post, or comments, come along. Gist's panel can ask for another number while it's open: it pastes that,
// which needs no permission, and then asks for the page again. `more`: has the page load so many, as it does for someone who scrolls down.
// It goes on while `going()`, says with `tell` how many are there, and gives back what puts the page as it was.
var gistWants = 20;
var gistAsk = (make, prepare, more) => {
  const KEYS = ['MetaLeft', 'MetaRight', 'AltLeft', 'AltRight'], LONGEST = 15_000, held = new Set();
  let asked = 0, turn = 0, ready, answer, heard = 0, there = null, back = null;   // there: how many answers so far, while they're being loaded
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
    asked = Date.now(); turn++; answer = there = back = null; gistWants = 20;
    ready = selected() ? null : Promise.resolve().then(prepare).catch(() => {});
  }, true);
  addEventListener('keyup', event => held.delete(event.code), true);
  addEventListener('blur', () => held.clear());
  addEventListener('paste', event => {
    const said = event.clipboardData?.getData('application/x-gist-more') ?? '';   // none at all is a number too
    if (!/^\d+$/.test(said)) return;
    const count = Math.min(Number(said), 2000);
    event.preventDefault(); event.stopImmediatePropagation();
    if (!more || !turn || Date.now() - asked > 3_600_000) return;
    const now = ++turn;
    asked = heard = Date.now(); answer = null; there = 0;
    // Once nobody asks any more, the panel is gone.
    ready = Promise.resolve(ready).then(async () => {
      if (now !== turn) return;
      gistWants = count;
      try { back = await more(count, () => now === turn && Date.now() - heard < 5000, n => { if (now === turn) there = n; }); } catch (error) { console.warn('Gist: no more answers.', error); }
    });
  }, true);
  addEventListener('copy', event => {
    if (!ready || there === null && (Date.now() - asked > LONGEST || selected())) return;
    heard = Date.now();
    event.preventDefault(); event.stopImmediatePropagation();
    const give = pairs => { for (const [type, value] of pairs) event.clipboardData.setData(type, value); };
    if (answer) { give(answer); ready = answer = there = null; gistWants = 20; return; }
    give([['application/x-gist-wait', '1'], ['application/x-gist-title', document.title], ['text/plain', location.href], ...(there === null ? [] : [['application/x-gist-count', String(there)]])]);
    if (answer === undefined) return;   // being made
    answer = undefined;
    const now = turn;
    ready.then(() => setTimeout(() => {   // after this copy has reached Gist
      if (now !== turn) return;
      try { answer = make(); } finally { back?.(); back = null; }
    }));
  }, true);
};
