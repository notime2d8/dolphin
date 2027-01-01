/* SPDX-License-Identifier: MIT
 * Sleep on an address without WaitOnAddress. On ARMv8.0 processors ntdll of Windows 11 22631 can miss the wake-up there;
 * SRW locks and condition variables cannot.
 * As an object in a program: the functions behind std::atomic::wait (instead of MSVCP140_ATOMIC_WAIT.dll).
 * With WAITFIX_DLL: Qt6CoreWait.dll, which Qt6Core.dll imports instead of api-ms-win-core-synch-l1-2-0.dll. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>

static __declspec(align(64)) struct { __declspec(align(64)) SRWLOCK lock; CONDITION_VARIABLE cond; } buckets[128];   /* zero = ready to use */

static unsigned hash(const volatile void *a) { return (uint32_t)((uintptr_t)a >> 2) * 0x9e3779b1u >> 25; }

static BOOL same(const volatile void *a, const void *b, size_t size)
{
   switch (size) {
   case 1: return *(const volatile uint8_t *)a == *(const uint8_t *)b;
   case 2: return *(const volatile uint16_t *)a == *(const uint16_t *)b;
   case 4: return *(const volatile uint32_t *)a == *(const uint32_t *)b;
   default: return *(const volatile uint64_t *)a == *(const uint64_t *)b;
   }
}

/* Contract of WaitOnAddress: returns at a wake-up, at once if the value differs; it may also return for no reason. */
static BOOL wait(const volatile void *a, const void *old, size_t size, DWORD ms)
{
   unsigned i = hash(a); BOOL ok = TRUE;
   if (size != 1 && size != 2 && size != 4 && size != 8) { SetLastError(ERROR_INVALID_PARAMETER); return FALSE; }
   AcquireSRWLockExclusive(&buckets[i].lock);
   if (same(a, old, size)) ok = SleepConditionVariableSRW(&buckets[i].cond, &buckets[i].lock, ms, 0);
   ReleaseSRWLockExclusive(&buckets[i].lock);   /* keeps the last error */
   return ok;
}

/* The lock is taken so that a waiter either sees the new value or already sleeps. All wake: addresses share a bucket. */
static void wake(const volatile void *a)
{
   unsigned i = hash(a);
   AcquireSRWLockExclusive(&buckets[i].lock);
   ReleaseSRWLockExclusive(&buckets[i].lock);
   WakeAllConditionVariable(&buckets[i].cond);
}

#ifdef WAITFIX_DLL
#pragma comment(linker, "/export:WaitOnAddress=FixWait /export:WakeByAddressSingle=FixWake /export:WakeByAddressAll=FixWake")
BOOL WINAPI FixWait(volatile VOID *a, PVOID old, SIZE_T size, DWORD ms) { return wait(a, old, size, ms); }
void WINAPI FixWake(PVOID a) { wake(a); }
#else
int __stdcall __std_atomic_wait_direct(const void *a, void *old, size_t size, unsigned long ms) { return wait(a, old, size, ms); }
void __stdcall __std_atomic_notify_one_direct(const void *a) { wake(a); }
void __stdcall __std_atomic_notify_all_direct(const void *a) { wake(a); }
#endif
