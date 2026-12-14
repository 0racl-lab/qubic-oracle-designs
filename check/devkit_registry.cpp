// Compile the patched interface registry of the dev kit's core-lite and initialise it.
#include <string>
#define NO_UEFI
#include "contract_core/pre_qpi_def.h"
#include "qpi/qpi.h"
#include "oracle_core/oracle_interfaces_def.h"
#include "network_messages/common_def.h"
#include "platform/memory.h"
#include <cstdio>
#include <cstring>
void setMem(void* buffer, unsigned long long size, unsigned char value) { memset(buffer, value, size); }
void copyMem(void* destination, const void* source, unsigned long long length) { memcpy(destination, source, length); }
int main()
{
    bool ok = OI::initOracleInterfaces() && OI::oracleInterfacesCount == 10
        && OI::oracleInterfaces[OI::ContentRead::oracleInterfaceIndex].querySize == 208
        && OI::oracleInterfaces[OI::HttpRead::oracleInterfaceIndex].querySize == 256;
    printf("   core-lite registry: %u interfaces, ContentRead at %u, HttpRead at %u: %s\n", OI::oracleInterfacesCount,
           OI::ContentRead::oracleInterfaceIndex, OI::HttpRead::oracleInterfaceIndex, ok ? "ok" : "FAILED");
    return ok ? 0 : 1;
}
