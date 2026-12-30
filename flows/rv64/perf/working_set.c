// One dependent value per 64-byte line. The runner appends the table
// after the program, outside the timed region. The step is odd, so each
// power-of-two working set is visited exactly once per pass.
extern void start_trigger(void);
extern void stop_trigger(void);

int main(void) {
    volatile const unsigned long *table = (void *)0x80100000;
    unsigned long sum = 0;
    unsigned index = 0;
    start_trigger();
    for (unsigned i = 0; i < 4*LINES; ++i) {
        sum += table[index*8];
        index = (index+STEP) & (LINES-1);
    }
    stop_trigger();
    return sum != 2UL*LINES*(LINES+1);
}
