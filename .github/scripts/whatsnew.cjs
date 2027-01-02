// Novità della versione per il Play Store: usato da ci.yml nelle PR verso main.
// Test: node --test '.github/scripts/*.test.cjs'

const NOTES = ['distribution/whatsnew/whatsnew-it-IT', 'distribution/whatsnew/whatsnew-en-US'];

const words = (text) => (text ?? '').replace(/\s+/g, ' ').trim();

// The files still empty or saying what the last release said. Both
// arguments map a path to its text; a path may be missing.
function staleNotes(base, head) {
  return NOTES.filter((path) => !words(head[path]) || words(head[path]) === words(base[path]));
}

module.exports = { NOTES, staleNotes };
