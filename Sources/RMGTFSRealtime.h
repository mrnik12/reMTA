#ifndef RM_GTFS_REALTIME_H
#define RM_GTFS_REALTIME_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    const uint8_t *bytes;
    size_t length;
} RMGTFSBytes;

typedef struct {
    RMGTFSBytes tripID;
    RMGTFSBytes routeID;
    RMGTFSBytes terminalStop;
    size_t platformIndex;
    uint64_t time;
    RMGTFSBytes serviceDate;
} RMGTFSArrival;

typedef struct {
    RMGTFSBytes stopID;
    uint64_t sequence;
    uint64_t arrivalTime;
    uint64_t departureTime;
    uint64_t relationship;
    bool arrivalCertain;
    bool departureCertain;
} RMGTFSStop;

typedef struct {
    uint64_t feedTimestamp;
    bool hasTrip;
    bool hasPosition;
    RMGTFSBytes positionStop;
    uint64_t positionSequence;
    uint64_t positionTimestamp;
    uint64_t positionStatus;
} RMGTFSJourney;

typedef void (*RMGTFSArrivalVisitor)(const RMGTFSArrival *arrival, void *context);
typedef void (*RMGTFSStopVisitor)(const RMGTFSStop *stop, void *context);

// The visitor's byte spans borrow the feed buffer and only live until the callback returns.
// Discard all visited rows if decoding returns false.
bool RMGTFSReadFeed(RMGTFSBytes feed, const RMGTFSBytes *platforms, size_t platformCount,
                    uint64_t *timestamp, RMGTFSArrivalVisitor visitor, void *context);
bool RMGTFSReadJourney(RMGTFSBytes feed, RMGTFSBytes tripID, RMGTFSBytes serviceDate,
                       RMGTFSJourney *journey, RMGTFSStopVisitor visitor, void *context);

#endif
