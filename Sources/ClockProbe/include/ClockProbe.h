#pragma once
typedef struct ClockReader ClockReader;
ClockReader *clock_reader_create(void);
void clock_reader_destroy(ClockReader *reader);
void clock_reader_sample(ClockReader *reader, double *cpu, double *gpu);
