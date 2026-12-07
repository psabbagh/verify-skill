const test = require('node:test');
const assert = require('node:assert');
const { add, divide } = require('../src/math.js');

test('adds two numbers', () => {
  assert.strictEqual(add(2, 3), 5);
});

test('adds negative numbers', () => {
  assert.strictEqual(add(-2, -3), -5);
});

test('divides', () => {
  assert.strictEqual(divide(10, 4), 2.5);
});

test('refuses to divide by zero', () => {
  assert.throws(() => divide(1, 0), /divide by zero/);
});
