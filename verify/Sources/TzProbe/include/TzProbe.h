#pragma once
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Loads the date library's timezone database (the one Valhalla's DateTime
/// uses) and writes a one-line summary into `buffer`. Returns 0 on success.
int harness_tz_probe(char *buffer, size_t size);
#ifdef __cplusplus
}
#endif
