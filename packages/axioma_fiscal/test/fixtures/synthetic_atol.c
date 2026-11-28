/* Synthetic ABI fault fixture. This is not the vendor library or hardware. */
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <wchar.h>

typedef struct { int opened; wchar_t settings[512]; wchar_t request[1024]; } handle;
const char *libfptr_get_version_string(void) {
#ifdef WRONG_VERSION
  return "unsupported";
#else
  return "10.10.9.0";
#endif
}
int libfptr_create(void **slot) { *slot = calloc(1, sizeof(handle)); return 0; }
void libfptr_destroy(void **slot) { free(*slot); *slot = NULL; }
int libfptr_set_settings(handle *h, const wchar_t *s) {
  wcsncpy(h->settings, s, 511);
  return wcsstr(s, L"badSettings") ? -1 : 0;
}
int libfptr_open(handle *h) {
  if (wcsstr(h->settings, L"openFails")) return -1;
  h->opened = 1; return 0;
}
int libfptr_close(handle *h) {
  if (wcsstr(h->settings, L"closeFails")) return -1;
  h->opened = 0; return 0;
}
int libfptr_is_opened(handle *h) { return h->opened; }
void libfptr_set_param_str(handle *h, int param, const wchar_t *s) {
  (void)param; wcsncpy(h->request, s, 1023);
}
int libfptr_process_json(handle *h) {
  if (wcsstr(h->request, L"delay")) usleep(250000);
  return wcsstr(h->request, L"uncertain") ? -1 : 0;
}
int libfptr_get_param_str(handle *h, int param, wchar_t *buffer, int capacity) {
  (void)param;
  if (wcsstr(h->request, L"zeroSize")) return 0;
  if (wcsstr(h->request, L"hugeSize")) return 262145;
  if (wcsstr(h->request, L"badRune")) { buffer[0] = 0xd800; return 2; }
  if (wcsstr(h->request, L"unterminated")) {
    for (int i = 0; i < capacity; i++) buffer[i] = L'a';
    return capacity;
  }
  if (wcsstr(h->request, L"growing")) return capacity + 1;
  if (wcsstr(h->request, L"large")) {
    const int required = 5013;
    if (capacity < required) return required;
    wcscpy(buffer, L"{\"value\":\"");
    for (int i = 10; i < 5010; i++) buffer[i] = L'x';
    wcscpy(buffer + 5010, L"\"}");
    return required;
  }
  const wchar_t *result = wcsstr(h->request, L"validateMarks") ? L"[]"
      : wcsstr(h->request, L"scalar") ? L"1"
      : wcsstr(h->request, L"malformed") ? L"invalid"
      : L"{\"value\":\"Касса 🌍\"}";
  int required = (int)wcslen(result) + 1;
  if (capacity >= required) wcscpy(buffer, result);
  return required;
}
