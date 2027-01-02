// Gist's keys in a page, and the copies Gist then makes (extension/ask.js).
export const press = async (page, keys = ['MetaLeft', 'MetaRight', 'AltLeft', 'AltRight']) => {
  for (const key of keys) await page.keyboard.down(key);
  for (const key of keys) await page.keyboard.up(key);
};
/** Copies until there is an answer other than "wait". What each copy had in it; null if the page left it alone. */
export const copies = async page => {
  const all = [];
  for (let n = 0; n < 120; n++) {
    all.push(await page.evaluate(() => {
      const got = {}, set = DataTransfer.prototype.setData; let mine = false;
      DataTransfer.prototype.setData = function (type, value) { mine = true; got[type] = value; return set.call(this, type, value); };
      document.execCommand('copy');
      DataTransfer.prototype.setData = set;
      return mine ? got : null;
    }));
    if (!all.at(-1)?.['application/x-gist-wait']) break;
    await page.waitForTimeout(100);
  }
  return all;
};
/** Asks for another number of answers, as the panel does: by pasting it. */
export const want = (page, count) => page.evaluate(count => {
  const clipboardData = new DataTransfer(); clipboardData.setData('application/x-gist-more', String(count));
  document.activeElement.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
}, count);
