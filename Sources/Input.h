#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct TWInput TWInput;
uint32_t twPreferredInput(uint32_t systemInput,int preferLaptop);
int twPreferLaptop(int enabled,int studioDefault,int lidOpen,int laptopAvailable);
TWInput *twPrepare(uint32_t device);
void twDestroy(TWInput *);
int twStart(TWInput *);
void twStop(TWInput *);
double twRate(TWInput *);
uint64_t twFirst(TWInput *);
int twFailed(TWInput *);
int twRunning(TWInput *);
uint32_t twRead(TWInput *,float *,uint32_t);
int twBufferTest(void);
#ifdef __cplusplus
}
#endif
