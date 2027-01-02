#include "ml_copy.h"
#include <stdlib.h>
int ml_copy(int64_t length, ml_read_fn src, void *in, ml_write_fn dst, void *out, ml_progress_fn progress, void *state, int64_t *written) {
    const int64_t limit = 256 * 1024;
    if (!written) return ML_INVALID;
    *written = 0;
    if (!src || !dst || length < 0) return ML_INVALID;
    if (progress && progress(state, 0)) return ML_CANCELLED;
    if (!length) return ML_OK;
    uint8_t *buffer = malloc((size_t)limit);
    if (!buffer) return ML_NOMEM;
    int status = ML_OK;
    while (*written < length) {
        int64_t want = length - *written;
        if (want > limit) want = limit;
        int64_t n = src(in, buffer, (size_t)want);
        if (n == 0) {status = ML_SHORT; break;}
        if (n < 0 || n > want) {status = ML_INPUT; break;}
        int64_t offset = 0;
        while (offset < n) {
            int64_t count = dst(out, buffer+offset, (size_t)(n-offset));
            if (count <= 0 || count > n-offset) {status = ML_OUTPUT; goto done;}
            *written += count;
            offset += count;
            if (progress && progress(state, *written)) {status = ML_CANCELLED; goto done;}
        }
    }
done:
    free(buffer);
    return status;
}
