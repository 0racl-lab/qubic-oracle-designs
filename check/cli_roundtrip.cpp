#include "qpi_adapter.h"
#include <cstdio>
int main(int argc, char** argv)
{
    // argv[1] interface name, argv[2] query string, argv[3] (optional) reply hex to format
    uint32_t idx = stringToOracleInterface(argv[1]);
    std::vector<uint8_t> q = parseOracleQueryParams(idx, argv[2]);
    if (q.empty()) return 2;
    fprintf(stderr, "%s\n", oracleQueryToString(idx, q).c_str());
    for (auto b : q) printf("%02x", b);
    printf("\n");
    if (argc > 3) {
        std::string h = argv[3]; std::vector<uint8_t> r(h.size() / 2);
        for (size_t i = 0; i < r.size(); ++i) r[i] = (uint8_t)strtoul(h.substr(2 * i, 2).c_str(), nullptr, 16);
        fprintf(stderr, "%s\n", oracleReplyToString(idx, r).c_str());
    }
    return 0;
}
