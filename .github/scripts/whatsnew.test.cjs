// node --test '.github/scripts/*.test.cjs'
const test = require('node:test');
const assert = require('node:assert/strict');
const { NOTES, staleNotes } = require('./whatsnew.cjs');

const [it, en] = NOTES;

test('the notes are the two files the Play Store upload reads', () => {
  assert.deepEqual(NOTES, ['distribution/whatsnew/whatsnew-it-IT', 'distribution/whatsnew/whatsnew-en-US']);
});

test('new text in both languages passes', () => {
  assert.deepEqual(staleNotes({ [it]: 'Prima', [en]: 'Before' }, { [it]: 'Dopo', [en]: 'After' }), []);
});

test('each language left as it was is named', () => {
  assert.deepEqual(staleNotes({ [it]: 'Prima', [en]: 'Before' }, { [it]: 'Dopo', [en]: 'Before' }), [en]);
  assert.deepEqual(staleNotes({ [it]: 'Prima', [en]: 'Before' }, { [it]: 'Prima', [en]: 'Before' }), [it, en]);
});

test('spaces and line ends alone are not new text', () => {
  assert.deepEqual(staleNotes({ [it]: 'Una riga', [en]: 'Before' }, { [it]: ' Una\r\nriga\n', [en]: 'After' }), [it]);
});

test('missing or empty notes never pass', () => {
  assert.deepEqual(staleNotes({ [it]: 'Prima', [en]: 'Before' }, { [it]: ' \n' }), [it, en]);
});

test('the first release has nothing to compare with', () => {
  assert.deepEqual(staleNotes({}, { [it]: 'Dopo', [en]: 'After' }), []);
});
