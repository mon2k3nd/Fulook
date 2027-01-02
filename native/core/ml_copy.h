#ifndef ML_COPY_H
#define ML_COPY_H
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef int64_t (*ml_read_fn)(void*,uint8_t*,size_t);
typedef int64_t (*ml_write_fn)(void*,const uint8_t*,size_t);
typedef int (*ml_progress_fn)(void*,int64_t);
enum ml_result { ML_OK=0, ML_INVALID=1, ML_SHORT=2, ML_INPUT=3, ML_OUTPUT=4, ML_CANCELLED=5, ML_NOMEM=6 };
/* Caller supplies already-authorized streams. No ownership transfer.
 * Reads EXACTLY length bytes. Sink may write fewer than requested.
 * Callback <0 is failure. progress != 0 requests cancellation.
 * ML_OK means bytes copied, not durable storage, integrity or receipt. */
int ml_copy(int64_t length, ml_read_fn src, void *in, ml_write_fn dst, void *out, ml_progress_fn progress, void *state, int64_t *written);
#ifdef __cplusplus
}
#endif
#endif
