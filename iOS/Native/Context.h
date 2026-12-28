#ifndef DIVE_FLIGHT_CONTEXT_H
#define DIVE_FLIGHT_CONTEXT_H
#include <stdint.h>
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct FlightContext FlightContext;
typedef struct RRDevice RRDevice;
// The context belongs to exactly one live, paired RRDevice. Free before
// closing that device. One lookup at a time. Inputs may run on another thread
// meanwhile. Return buffers use rr_string_free.
FlightContext *flight_context_new(void);
void flight_context_free(FlightContext *);
// Only process identity is returned, never screen contents.
char *flight_context_read(FlightContext *, RRDevice *, uint32_t timeout_ms);
// What the app in front calls its controls and where they are, for the AI on
// this phone. Never what was typed. Same rules as flight_context_read.
char *flight_context_names(FlightContext *, RRDevice *, uint32_t timeout_ms);
// Ends iOS's helper for these lookups after it stopped answering. iOS starts it
// again with the next lookup. False when that wasn't possible.
bool flight_context_heal(RRDevice *);
// Reopen only this connection's touch channel. Sends no input.
bool flight_refresh_touch(RRDevice *);

// Which of the phone's own screens is lit, its size and how it is turned. Safe
// beside inputs. Notes a fold, so the next touch goes to the lit screen.
char *flight_screen_read(RRDevice *, uint32_t timeout_ms);

// Open the touch and key channels before the first action. Sends no input.
bool flight_warm(RRDevice *);

// App names, read once per session and matched here. Safe beside inputs. Free
// after the last lookup has returned.
typedef struct FlightNames FlightNames;
FlightNames *flight_names_new(void);
void flight_names_free(FlightNames *);
bool flight_names_load(FlightNames *, RRDevice *);
char *flight_resolve_application(FlightNames *, RRDevice *, const char *name);

// Bring the app a process belongs to back to the front, or the Home Screen if
// that is what it was. Its identity stays here. Null, and no input, when it
// can't tell.
char *flight_bring_back(FlightNames *, RRDevice *, int32_t pid);

// The label of the app a process belongs to, for the owner's own report. Null
// when it can't tell.
char *flight_front_name(FlightNames *, RRDevice *, int32_t pid);

// Open an https address in Safari. Sends no input.
char *flight_open_page(RRDevice *, const char *address);
#ifdef __cplusplus
}
#endif
#endif
