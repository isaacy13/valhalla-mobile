#include "TzProbe.h"

#include <chrono>
#include <cstdio>
#include <exception>
#include <string>

#include <date/tz.h>

int harness_tz_probe(char *buffer, size_t size) {
    try {
        const auto &db = date::get_tzdb();
        const auto *denver = date::locate_zone("America/Denver");
        const auto when = date::sys_days{date::year{2026} / 7 / 1};
        const auto info = denver->get_info(when);
        std::snprintf(buffer, size, "tzdb %s, %zu zones, %s on 2026-07-01 is UTC%+lld min (%s)",
                      db.version.c_str(), db.zones.size(), denver->name().c_str(),
                      (long long)std::chrono::duration_cast<std::chrono::minutes>(info.offset).count(),
                      info.abbrev.c_str());
        return 0;
    } catch (const std::exception &e) {
        std::snprintf(buffer, size, "tz error: %s", e.what());
        return 1;
    }
}
