#include <CoreFoundation/CoreFoundation.h>
#include <CoreServices/CoreServices.h>
#include <os/log.h>

extern Boolean HashmarkImportMarkdown(CFMutableDictionaryRef attributes,
                                      CFStringRef contentTypeUTI,
                                      CFStringRef pathToFile);

// 70D870D3-2A45-47EA-9C0E-5E8DDF26D575
#define PLUGIN_ID CFUUIDGetConstantUUIDWithBytes(NULL, \
    0x70, 0xD8, 0x70, 0xD3, 0x2A, 0x45, 0x47, 0xEA, \
    0x9C, 0x0E, 0x5E, 0x8D, 0xDF, 0x26, 0xD5, 0x75)

typedef struct {
    MDImporterInterfaceStruct *vtable;
    CFUUIDRef factoryID;
    UInt32 refCount;
} ImporterPluginType;

static HRESULT importerQueryInterface(void *, REFIID, LPVOID *);
static ULONG importerAddRef(void *);
static ULONG importerRelease(void *);
static Boolean importerGetMetadata(void *, CFMutableDictionaryRef, CFStringRef, CFStringRef);

static MDImporterInterfaceStruct vtable = {
    NULL,
    importerQueryInterface,
    importerAddRef,
    importerRelease,
    importerGetMetadata
};

static ImporterPluginType *allocImporter(CFUUIDRef factoryID) {
    ImporterPluginType *instance = (ImporterPluginType *)malloc(sizeof(ImporterPluginType));
    instance->vtable = &vtable;
    instance->factoryID = CFRetain(factoryID);
    instance->refCount = 1;
    CFPlugInAddInstanceForFactory(factoryID);
    return instance;
}

static void deallocImporter(ImporterPluginType *instance) {
    CFUUIDRef factoryID = instance->factoryID;
    free(instance);
    if (factoryID) {
        CFPlugInRemoveInstanceForFactory(factoryID);
        CFRelease(factoryID);
    }
}

void *MetadataImporterPluginFactory(CFAllocatorRef allocator, CFUUIDRef typeID) {
    (void)allocator;
    os_log_debug(OS_LOG_DEFAULT, "HashmarkMarkdown importer factory called");
    if (CFEqual(typeID, kMDImporterTypeID))
        return allocImporter(PLUGIN_ID);
    return NULL;
}

static HRESULT importerQueryInterface(void *self, REFIID iid, LPVOID *out) {
    CFUUIDRef interfaceID = CFUUIDCreateFromUUIDBytes(kCFAllocatorDefault, iid);
    if (CFEqual(interfaceID, kMDImporterInterfaceID)) {
        CFRelease(interfaceID);
        ((ImporterPluginType *)self)->vtable->AddRef(self);
        *out = self;
        return S_OK;
    }
    if (CFEqual(interfaceID, IUnknownUUID)) {
        CFRelease(interfaceID);
        ((ImporterPluginType *)self)->vtable->AddRef(self);
        *out = self;
        return S_OK;
    }
    CFRelease(interfaceID);
    *out = NULL;
    return E_NOINTERFACE;
}

static ULONG importerAddRef(void *self) {
    return ++((ImporterPluginType *)self)->refCount;
}

static ULONG importerRelease(void *self) {
    ImporterPluginType *instance = (ImporterPluginType *)self;
    if (--instance->refCount == 0) {
        deallocImporter(instance);
        return 0;
    }
    return instance->refCount;
}

static Boolean importerGetMetadata(void *self, CFMutableDictionaryRef attributes,
                                   CFStringRef contentTypeUTI, CFStringRef pathToFile) {
    (void)self;
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("com.toddw.Hashmark.MarkdownImporter", "import"); });
    Boolean ok = HashmarkImportMarkdown(attributes, contentTypeUTI, pathToFile);
    os_log_debug(log, "import %{public}@ -> %d (%ld attributes)", pathToFile, (int)ok, (long)CFDictionaryGetCount(attributes));
    return ok;
}
