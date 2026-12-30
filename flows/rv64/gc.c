// Passed in fa0/fa1 and returned in fa0 under LP64D.
double polynomial(double x, double y) {
    volatile double product = x * y;
    return product + y;
}
