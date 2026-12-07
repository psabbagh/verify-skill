function add(a, b) {
  return a + b;
}

function divide(a, b) {
  if (b === 0) throw new Error('cannot divide by zero');
  return a / b;
}

module.exports = { add, divide };
