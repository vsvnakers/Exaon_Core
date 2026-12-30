// No libatomic or runtime. Exercise native compiler lowering for LP64 and LP64D.
int exercise_atomics(unsigned long *word) {
    if (__atomic_fetch_add(word, 7, __ATOMIC_ACQ_REL) != 0)
        return 1;
    unsigned long expected = 1;
    if (__atomic_compare_exchange_n(word, &expected, 9, 0, __ATOMIC_SEQ_CST, __ATOMIC_ACQUIRE)
        || expected != 7)
        return 2;
    if (!__atomic_compare_exchange_n(word, &expected, 11, 0, __ATOMIC_SEQ_CST, __ATOMIC_ACQUIRE))
        return 3;
    return __atomic_load_n(word, __ATOMIC_ACQUIRE) != 11;
}
