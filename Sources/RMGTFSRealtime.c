#include "RMGTFSRealtime.h"
#include <string.h>

typedef struct {
    const uint8_t *next;
    size_t left;
    bool failed;
} RMReader;

typedef struct {
    uint32_t number;
    uint32_t wire;
    uint64_t integer;
    RMGTFSBytes data;
} RMField;

static RMReader RMRead(RMGTFSBytes bytes)
{
    return (RMReader){bytes.bytes, bytes.length, false};
}

static uint64_t RMVarint(RMReader *reader)
{
    uint64_t result = 0;
    for (unsigned shift = 0; reader->left && shift < 64; shift += 7) {
        uint8_t byte = *reader->next++;
        reader->left--;
        if (shift == 63 && byte > 1) {
            break;
        }
        result |= (uint64_t)(byte & 0x7f) << shift;
        if (!(byte & 0x80)) {
            return result;
        }
    }
    reader->failed = true;
    return 0;
}

static bool RMNext(RMReader *reader, RMField *field)
{
    if (!reader->left || reader->failed) {
        return false;
    }
    uint64_t tag = RMVarint(reader);
    if (reader->failed || tag < 8 || tag > UINT32_MAX) {
        reader->failed = true;
        return false;
    }
    *field = (RMField){.number = (uint32_t)(tag >> 3), .wire = (uint32_t)(tag & 7)};
    uint64_t length = 0;
    switch (field->wire) {
        case 0: field->integer = RMVarint(reader); return !reader->failed;
        case 1: length = 8; break;
        case 2: length = RMVarint(reader); break;
        case 5: length = 4; break;
        default: reader->failed = true; return false;
    }
    if (reader->failed || length > reader->left) {
        reader->failed = true;
        return false;
    }
    field->data = (RMGTFSBytes){reader->next, (size_t)length};
    reader->next += (size_t)length;
    reader->left -= (size_t)length;
    return true;
}

static bool RMEventTime(RMGTFSBytes data, uint64_t *time, bool *certain)
{
    RMReader reader = RMRead(data);
    RMField field;
    while (RMNext(&reader, &field)) {
        if (field.number == 2 && field.wire == 0 && field.integer <= INT64_MAX) {
            *time = field.integer;
        } else if (field.number == 3 && field.wire == 0) {
            *certain = field.integer == 0;
        }
    }
    return !reader.failed;
}

static bool RMStop(RMGTFSBytes data, RMGTFSStop *stop)
{
    RMReader reader = RMRead(data);
    RMField field;
    while (RMNext(&reader, &field)) {
        if (field.number == 1 && field.wire == 0) {
            stop->sequence = field.integer;
        } else if (field.number == 4 && field.wire == 2) {
            stop->stopID = field.data;
        } else if (field.number == 5 && field.wire == 0) {
            stop->relationship = field.integer;
        } else if (field.number == 2 && field.wire == 2 &&
                   !RMEventTime(field.data, &stop->arrivalTime, &stop->arrivalCertain)) {
            return false;
        } else if (field.number == 3 && field.wire == 2 &&
                   !RMEventTime(field.data, &stop->departureTime, &stop->departureCertain)) {
            return false;
        }
    }
    return !reader.failed;
}

static bool RMReadDescriptor(RMGTFSBytes data, RMGTFSArrival *arrival, uint64_t *relationship)
{
    RMReader reader = RMRead(data);
    RMField field;
    while (RMNext(&reader, &field)) {
        if (field.number == 1 && field.wire == 2) {
            arrival->tripID = field.data;
        } else if (field.number == 3 && field.wire == 2) {
            arrival->serviceDate = field.data;
        } else if (field.number == 5 && field.wire == 2) {
            arrival->routeID = field.data;
        } else if (field.number == 4 && field.wire == 0) {
            *relationship = field.integer;
        }
    }
    return !reader.failed;
}

static bool RMReadTrip(RMGTFSBytes data, const RMGTFSBytes *platforms, size_t platformCount,
                       RMGTFSArrivalVisitor visitor, void *context)
{
    RMReader reader = RMRead(data);
    RMField field;
    RMGTFSArrival arrival = {0};
    uint64_t relationship = 0;
    // One train can visit several listed platforms in a station complex.
    uint64_t matchedTimes[16] = {0};
    while (RMNext(&reader, &field)) {
        if (field.number == 1 && field.wire == 2 && !RMReadDescriptor(field.data, &arrival, &relationship)) {
            return false;
        }
        if (field.number != 2 || field.wire != 2) {
            continue;
        }
        RMGTFSStop stop = {0};
        if (!RMStop(field.data, &stop)) {
            return false;
        }
        // A skipped stop is neither a call nor a destination.
        if (!stop.stopID.length || stop.relationship == 1) {
            continue;
        }
        arrival.terminalStop = stop.stopID;
        uint64_t time = stop.arrivalTime ? stop.arrivalTime : stop.departureTime;
        if (!time || stop.relationship == 2) {
            continue;
        }
        for (size_t index = 0; index < platformCount; index++) {
            if (platforms[index].length == stop.stopID.length &&
                memcmp(platforms[index].bytes, stop.stopID.bytes, stop.stopID.length) == 0 &&
                (!matchedTimes[index] || time < matchedTimes[index])) {
                matchedTimes[index] = time;
            }
        }
    }
    if (reader.failed) {
        return false;
    }
    if (relationship == 3 || relationship == 7 || !arrival.tripID.length || !arrival.routeID.length) {
        return true;
    }
    for (size_t index = 0; index < platformCount; index++) {
        if (matchedTimes[index]) {
            arrival.platformIndex = index;
            arrival.time = matchedTimes[index];
            visitor(&arrival, context);
        }
    }
    return true;
}

static bool RMReadEntity(RMGTFSBytes data, const RMGTFSBytes *platforms, size_t platformCount,
                         RMGTFSArrivalVisitor visitor, void *context)
{
    RMReader reader = RMRead(data);
    RMField field;
    RMGTFSBytes trip = {0};
    bool deleted = false;
    while (RMNext(&reader, &field)) {
        if (field.number == 2 && field.wire == 0) {
            deleted = field.integer != 0;
        } else if (field.number == 3 && field.wire == 2) {
            trip = field.data;
        }
    }
    return !reader.failed && (deleted || !trip.length || RMReadTrip(trip, platforms, platformCount, visitor, context));
}

static bool RMHeader(RMGTFSBytes data, uint64_t *timestamp)
{
    RMReader reader = RMRead(data);
    RMField field;
    uint64_t incrementality = 0;
    while (RMNext(&reader, &field)) {
        if (field.number == 2 && field.wire == 0) {
            incrementality = field.integer;
        } else if (field.number == 3 && field.wire == 0) {
            *timestamp = field.integer;
        }
    }
    return !reader.failed && incrementality == 0 && *timestamp > 0 && *timestamp <= INT64_MAX;
}

bool RMGTFSReadFeed(RMGTFSBytes feed, const RMGTFSBytes *platforms, size_t platformCount,
                    uint64_t *timestamp, RMGTFSArrivalVisitor visitor, void *context)
{
    if (!feed.bytes || !timestamp || !visitor || (platformCount && !platforms) || platformCount > 16) {
        return false;
    }
    *timestamp = 0;
    RMReader reader = RMRead(feed);
    RMField field;
    while (RMNext(&reader, &field)) {
        if (field.number == 1 && field.wire == 2 && !RMHeader(field.data, timestamp)) {
            return false;
        }
        if (field.number == 2 && field.wire == 2 &&
            !RMReadEntity(field.data, platforms, platformCount, visitor, context)) {
            return false;
        }
    }
    return !reader.failed && *timestamp > 0;
}

static bool RMEqualBytes(RMGTFSBytes first, RMGTFSBytes second)
{
    return first.length && first.length == second.length &&
           memcmp(first.bytes, second.bytes, first.length) == 0;
}

static bool RMTripMatches(RMGTFSArrival descriptor, RMGTFSBytes tripID, RMGTFSBytes serviceDate)
{
    return RMEqualBytes(descriptor.tripID, tripID) &&
           (!serviceDate.length || RMEqualBytes(descriptor.serviceDate, serviceDate));
}

static bool RMJourneyTrip(RMGTFSBytes data, RMGTFSBytes tripID, RMGTFSBytes serviceDate,
                          RMGTFSJourney *journey, RMGTFSStopVisitor visitor, void *context)
{
    RMReader reader = RMRead(data);
    RMField field;
    while (RMNext(&reader, &field)) {
        if (field.number == 1 && field.wire == 2) {
            RMGTFSArrival descriptor = {0};
            uint64_t relationship = 0;
            if (!RMReadDescriptor(field.data, &descriptor, &relationship)) {
                return false;
            }
            if (!RMTripMatches(descriptor, tripID, serviceDate) || relationship == 3 || relationship == 7) {
                return true;
            }
            journey->hasTrip = true;
            reader = RMRead(data);
            while (RMNext(&reader, &field)) {
                if (field.number == 2 && field.wire == 2) {
                    RMGTFSStop stop = {0};
                    if (!RMStop(field.data, &stop)) {
                        return false;
                    }
                    if (stop.stopID.length) {
                        visitor(&stop, context);
                    }
                }
            }
            break;
        }
    }
    return !reader.failed;
}

static bool RMJourneyPosition(RMGTFSBytes data, RMGTFSBytes tripID, RMGTFSBytes serviceDate, RMGTFSJourney *journey)
{
    RMReader reader = RMRead(data);
    RMField field;
    RMGTFSJourney position = {.positionStatus = 2}; // IN_TRANSIT_TO is the protocol default.
    RMGTFSArrival descriptor = {0};
    uint64_t relationship = 0;
    while (RMNext(&reader, &field)) {
        if (field.number == 1 && field.wire == 2) {
            if (!RMReadDescriptor(field.data, &descriptor, &relationship)) {
                return false;
            }
            if (!RMTripMatches(descriptor, tripID, serviceDate)) {
                return true;
            }
        } else if (field.number == 3 && field.wire == 0) {
            position.positionSequence = field.integer;
        } else if (field.number == 4 && field.wire == 0) {
            position.positionStatus = field.integer;
        } else if (field.number == 5 && field.wire == 0) {
            position.positionTimestamp = field.integer;
        } else if (field.number == 7 && field.wire == 2) {
            position.positionStop = field.data;
        }
    }
    if (reader.failed) {
        return false;
    }
    if (RMTripMatches(descriptor, tripID, serviceDate) && position.positionStatus <= 2 &&
        (position.positionStop.length || position.positionSequence) &&
        position.positionTimestamp > 0 && position.positionTimestamp <= INT64_MAX &&
        position.positionTimestamp >= journey->positionTimestamp) {
        journey->hasPosition = true;
        journey->positionStop = position.positionStop;
        journey->positionSequence = position.positionSequence;
        journey->positionTimestamp = position.positionTimestamp;
        journey->positionStatus = position.positionStatus;
    }
    return true;
}

bool RMGTFSReadJourney(RMGTFSBytes feed, RMGTFSBytes tripID, RMGTFSBytes serviceDate,
                       RMGTFSJourney *journey, RMGTFSStopVisitor visitor, void *context)
{
    if (!feed.bytes || !tripID.bytes || !journey || !visitor) {
        return false;
    }
    *journey = (RMGTFSJourney){0};
    RMReader reader = RMRead(feed);
    RMField field;
    while (RMNext(&reader, &field)) {
        if (field.number == 1 && field.wire == 2 && !RMHeader(field.data, &journey->feedTimestamp)) {
            return false;
        }
        if (field.number != 2 || field.wire != 2) {
            continue;
        }
        RMReader entity = RMRead(field.data);
        RMField item;
        RMGTFSBytes trip = {0}, position = {0};
        bool deleted = false;
        while (RMNext(&entity, &item)) {
            if (item.number == 2 && item.wire == 0) {
                deleted = item.integer != 0;
            } else if (item.number == 3 && item.wire == 2) {
                trip = item.data;
            } else if (item.number == 4 && item.wire == 2) {
                position = item.data;
            }
        }
        if (entity.failed) {
            return false;
        }
        if (!deleted && ((!journey->hasTrip && trip.length &&
                          !RMJourneyTrip(trip, tripID, serviceDate, journey, visitor, context)) ||
                         (position.length && !RMJourneyPosition(position, tripID, serviceDate, journey)))) {
            return false;
        }
    }
    return !reader.failed && journey->feedTimestamp > 0;
}
