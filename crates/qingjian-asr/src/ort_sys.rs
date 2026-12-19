#![allow(unused_unsafe)] // 调用点常常已经在 unsafe 块里

//! ONNX Runtime 1.16.3 C API 的最小绑定：按路径 `libloading` 载入动态库，只用到会话、张量、元数据这几组函数。
//! 运行库以 `OrtGetApiBase()->GetApi(16)` 返回的函数表为准（字段顺序见 `ort_api.rs`），不静态链接，
//! 也不引 `ort`/`onnxruntime` crate——OHOS 只有 1.16.3 的预编译库，新 crate 要 1.24。

use std::ffi::{CStr, CString, c_char, c_void};
use std::path::Path;
use std::ptr;
use std::sync::{Arc, OnceLock};

use libloading::Library;

use crate::error::AsrError;
use crate::ort_api::{OrtApi, OrtApiBase};

/// 把 `OrtApi` 里的槽位转成具体函数指针。
macro_rules! call {
    ($api:expr, $field:ident: $ty:ty) => {{
        let slot: *const c_void = $api.$field;
        debug_assert_eq!(
            std::mem::size_of::<*const c_void>(),
            std::mem::size_of::<$ty>()
        );
        unsafe { std::mem::transmute_copy::<*const c_void, $ty>(&slot) }
    }};
}

#[repr(C)]
pub struct OrtStatus {
    _private: [u8; 0],
}
#[repr(C)]
pub struct OrtEnv {
    _private: [u8; 0],
}
#[repr(C)]
pub struct OrtSession {
    _private: [u8; 0],
}
#[repr(C)]
pub struct OrtSessionOptions {
    _private: [u8; 0],
}
#[repr(C)]
pub struct OrtValue {
    _private: [u8; 0],
}
#[repr(C)]
pub struct OrtAllocator {
    _private: [u8; 0],
}
#[repr(C)]
pub struct OrtMemoryInfo {
    _private: [u8; 0],
}
#[repr(C)]
pub struct OrtTypeInfo {
    _private: [u8; 0],
}
#[repr(C)]
pub struct OrtTensorTypeAndShapeInfo {
    _private: [u8; 0],
}
#[repr(C)]
pub struct OrtModelMetadata {
    _private: [u8; 0],
}

const ORT_API_VERSION: u32 = 16;
const ORT_LOGGING_LEVEL_ERROR: i32 = 3;
const ORT_ENABLE_ALL: i32 = 99;
const ORT_ARENA_ALLOCATOR: i32 = 1;
const ORT_MEM_TYPE_DEFAULT: i32 = 0;
pub const TENSOR_FLOAT32: i32 = 1;
pub const TENSOR_INT64: i32 = 7;

/// 运行库文件名（也是 SONAME）：按路径打不开时按它取进程里已加载的那一份。
#[cfg(windows)]
pub const RUNTIME_NAME: &str = "onnxruntime.dll";
#[cfg(not(windows))]
pub const RUNTIME_NAME: &str = "libonnxruntime.so";

struct Runtime {
    api: &'static OrtApi,
    #[allow(dead_code)]
    library: Library,
    allocator: *mut OrtAllocator,
}

unsafe impl Send for Runtime {}
unsafe impl Sync for Runtime {}

static RUNTIME: OnceLock<Arc<Runtime>> = OnceLock::new();

/// 按路径加载 ONNX Runtime（整个进程只真正加载一次；再次用同一路径直接复用）。
pub fn load_runtime(path: &Path) -> Result<(), AsrError> {
    if RUNTIME.get().is_some() {
        return Ok(());
    }
    let library = match unsafe { Library::new(path) } {
        Ok(library) => library,
        // 鸿蒙容器（模拟器）里 /proc/self/maps 给的是宿主机路径，按它 open 不到；
        // 库随 HAP 链接进了进程，按 SONAME 能直接拿到已加载的那一份（真机走不到这里）。
        Err(error) => unsafe { Library::new(RUNTIME_NAME) }
            .map_err(|_| AsrError::Runtime(format!("加载 {} 失败：{error}", path.display())))?,
    };
    let get_api_base: libloading::Symbol<unsafe extern "system" fn() -> *const OrtApiBase> =
        unsafe { library.get(b"OrtGetApiBase\0") }
            .map_err(|error| AsrError::Runtime(format!("找不到 OrtGetApiBase：{error}")))?;
    let base = unsafe { get_api_base() };
    if base.is_null() {
        return Err(AsrError::Runtime("OrtGetApiBase 返回空".to_owned()));
    }
    let version = unsafe {
        let text = ((*base).GetVersionString)();
        if text.is_null() {
            "unknown".to_owned()
        } else {
            CStr::from_ptr(text).to_string_lossy().into_owned()
        }
    };
    if !version.starts_with("1.16") {
        tracing::warn!(%version, "ONNX Runtime version is not 1.16; API table may mismatch");
    }
    let api = unsafe { ((*base).GetApi)(ORT_API_VERSION) };
    if api.is_null() {
        return Err(AsrError::Runtime(format!(
            "ONNX Runtime {version} 不支持 API {ORT_API_VERSION}"
        )));
    }
    let api: &'static OrtApi = unsafe { &*api };
    let mut allocator = ptr::null_mut();
    check(unsafe {
        call!(api, GetAllocatorWithDefaultOptions: unsafe extern "system" fn(*mut *mut OrtAllocator) -> *mut OrtStatus)(
            &mut allocator,
        )
    })?;
    if allocator.is_null() {
        return Err(AsrError::Runtime("拿不到默认分配器".to_owned()));
    }
    let runtime = Arc::new(Runtime {
        api,
        library,
        allocator,
    });
    let _ = RUNTIME.set(runtime);
    Ok(())
}

fn runtime() -> Result<Arc<Runtime>, AsrError> {
    RUNTIME
        .get()
        .cloned()
        .ok_or_else(|| AsrError::Runtime("ONNX Runtime 还没加载".to_owned()))
}

fn api() -> Result<&'static OrtApi, AsrError> {
    Ok(RUNTIME
        .get()
        .ok_or_else(|| AsrError::Runtime("ONNX Runtime 还没加载".to_owned()))?
        .api)
}

fn check(status: *mut OrtStatus) -> Result<(), AsrError> {
    if status.is_null() {
        return Ok(());
    }
    let runtime = runtime()?;
    let message = unsafe {
        let getter = call!(
            runtime.api,
            GetErrorMessage: unsafe extern "system" fn(*const OrtStatus) -> *const c_char
        );
        let text = getter(status);
        let message = if text.is_null() {
            "unknown onnxruntime error".to_owned()
        } else {
            CStr::from_ptr(text).to_string_lossy().into_owned()
        };
        let release = call!(
            runtime.api,
            ReleaseStatus: unsafe extern "system" fn(*mut OrtStatus)
        );
        release(status);
        message
    };
    Err(AsrError::Runtime(message))
}

/// 释放运行时用分配器返回的字符串（`SessionGetInputName` 等）。
fn free_allocator_string(runtime: &Runtime, ptr: *mut c_char) {
    if ptr.is_null() {
        return;
    }
    unsafe {
        let free = call!(
            runtime.api,
            AllocatorFree: unsafe extern "system" fn(*mut OrtAllocator, *mut c_void) -> *mut OrtStatus
        );
        let status = free(runtime.allocator, ptr as *mut c_void);
        if !status.is_null() {
            let release = call!(
                runtime.api,
                ReleaseStatus: unsafe extern "system" fn(*mut OrtStatus)
            );
            release(status);
        }
    }
}

/// ONNX Runtime 环境：整个进程只建一次（ORT 建议一个 Env，也避免切换识别方式时两个 Env 并存）。
pub struct Env {
    raw: *mut OrtEnv,
}

unsafe impl Send for Env {}
unsafe impl Sync for Env {}

static ENV: OnceLock<Result<Env, String>> = OnceLock::new();

pub fn env() -> Result<&'static Env, AsrError> {
    match ENV.get_or_init(|| Env::create().map_err(|error| error.to_string())) {
        Ok(env) => Ok(env),
        Err(message) => Err(AsrError::Runtime(message.clone())),
    }
}

impl Env {
    fn create() -> Result<Self, AsrError> {
        let api = api()?;
        let mut raw = ptr::null_mut();
        let log_id = CString::new("qingjian").unwrap_or_default();
        check(unsafe {
            call!(
                api,
                CreateEnv: unsafe extern "system" fn(i32, *const c_char, *mut *mut OrtEnv) -> *mut OrtStatus
            )(ORT_LOGGING_LEVEL_ERROR, log_id.as_ptr(), &mut raw)
        })?;
        Ok(Self { raw })
    }

    fn raw(&self) -> *mut OrtEnv {
        self.raw
    }
}

/// 编码器 / 解码器 / 联合网络这类只读会话。
pub struct Session {
    raw: *mut OrtSession,
    memory_info: *mut OrtMemoryInfo,
    input_names: Vec<CString>,
    output_names: Vec<CString>,
    /// 会话输入的类型与形状（符号维按 1）。
    pub inputs: Vec<InputSpec>,
}

/// 一个会话输入的类型与形状。
#[derive(Debug, Clone)]
pub struct InputSpec {
    pub dtype: i32,
    pub shape: Vec<usize>,
}

impl Session {
    pub fn load(path: &Path, threads: usize, optimize: bool) -> Result<Self, AsrError> {
        let env = env()?;
        let runtime = runtime()?;
        let api = runtime.api;
        let mut options = ptr::null_mut();
        check(unsafe {
            call!(
                api,
                CreateSessionOptions: unsafe extern "system" fn(*mut *mut OrtSessionOptions) -> *mut OrtStatus
            )(&mut options)
        })?;
        {
            let set_level = call!(
                api,
                SetSessionGraphOptimizationLevel: unsafe extern "system" fn(*mut OrtSessionOptions, i32) -> *mut OrtStatus
            );
            let set_intra = call!(
                api,
                SetIntraOpNumThreads: unsafe extern "system" fn(*mut OrtSessionOptions, i32) -> *mut OrtStatus
            );
            let set_inter = call!(
                api,
                SetInterOpNumThreads: unsafe extern "system" fn(*mut OrtSessionOptions, i32) -> *mut OrtStatus
            );
            let result = unsafe {
                let first = if optimize {
                    check(set_level(options, ORT_ENABLE_ALL))
                } else {
                    Ok(())
                };
                first
                    .and_then(|_| check(set_intra(options, threads as i32)))
                    .and_then(|_| check(set_inter(options, 1)))
            };
            if let Err(error) = result {
                unsafe {
                    call!(
                        api,
                        ReleaseSessionOptions: unsafe extern "system" fn(*mut OrtSessionOptions)
                    )(options);
                }
                return Err(error);
            }
        }

        let path_ptr = model_path(path);
        let mut raw = ptr::null_mut();
        let created = unsafe {
            let create = call!(
                api,
                CreateSession: unsafe extern "system" fn(*const OrtEnv, *const OrtChar, *const OrtSessionOptions, *mut *mut OrtSession) -> *mut OrtStatus
            );
            check(create(env.raw(), path_ptr.as_ptr(), options, &mut raw))
        };
        unsafe {
            call!(
                api,
                ReleaseSessionOptions: unsafe extern "system" fn(*mut OrtSessionOptions)
            )(options);
        }
        created?;

        let mut memory_info = ptr::null_mut();
        let info_result = unsafe {
            call!(
                api,
                CreateCpuMemoryInfo: unsafe extern "system" fn(i32, i32, *mut *mut OrtMemoryInfo) -> *mut OrtStatus
            )(ORT_ARENA_ALLOCATOR, ORT_MEM_TYPE_DEFAULT, &mut memory_info)
        };
        if let Err(error) = check(info_result) {
            unsafe {
                call!(api, ReleaseSession: unsafe extern "system" fn(*mut OrtSession))(raw);
            }
            return Err(error);
        }

        let mut session = Self {
            raw,
            memory_info,
            input_names: Vec::new(),
            output_names: Vec::new(),
            inputs: Vec::new(),
        };
        session.load_names()?;
        session.load_input_specs()?;
        Ok(session)
    }

    fn load_names(&mut self) -> Result<(), AsrError> {
        let runtime = runtime()?;
        let api = runtime.api;
        let session = self.raw;
        let mut input_count = 0usize;
        let mut output_count = 0usize;
        unsafe {
            let count_inputs = call!(
                api,
                SessionGetInputCount: unsafe extern "system" fn(*const OrtSession, *mut usize) -> *mut OrtStatus
            );
            check(count_inputs(session, &mut input_count))?;
            let count_outputs = call!(
                api,
                SessionGetOutputCount: unsafe extern "system" fn(*const OrtSession, *mut usize) -> *mut OrtStatus
            );
            check(count_outputs(session, &mut output_count))?;
            let input_name = call!(
                api,
                SessionGetInputName: unsafe extern "system" fn(*const OrtSession, usize, *mut OrtAllocator, *mut *mut c_char) -> *mut OrtStatus
            );
            let output_name = call!(
                api,
                SessionGetOutputName: unsafe extern "system" fn(*const OrtSession, usize, *mut OrtAllocator, *mut *mut c_char) -> *mut OrtStatus
            );
            for index in 0..input_count {
                let mut name = ptr::null_mut();
                check(input_name(session, index, runtime.allocator, &mut name))?;
                let text = CStr::from_ptr(name).to_owned();
                free_allocator_string(&runtime, name);
                self.input_names.push(text);
            }
            for index in 0..output_count {
                let mut name = ptr::null_mut();
                check(output_name(session, index, runtime.allocator, &mut name))?;
                let text = CStr::from_ptr(name).to_owned();
                free_allocator_string(&runtime, name);
                self.output_names.push(text);
            }
        }
        Ok(())
    }

    fn load_input_specs(&mut self) -> Result<(), AsrError> {
        let api = api()?;
        let mut specs = Vec::with_capacity(self.input_names.len());
        let get_type_info = call!(
            api,
            SessionGetInputTypeInfo: unsafe extern "system" fn(*const OrtSession, usize, *mut *mut OrtTypeInfo) -> *mut OrtStatus
        );
        let cast_tensor = call!(
            api,
            CastTypeInfoToTensorInfo: unsafe extern "system" fn(*const OrtTypeInfo, *mut *const OrtTensorTypeAndShapeInfo) -> *mut OrtStatus
        );
        let get_element_type = call!(
            api,
            GetTensorElementType: unsafe extern "system" fn(*const OrtTensorTypeAndShapeInfo, *mut i32) -> *mut OrtStatus
        );
        let get_dims_count = call!(
            api,
            GetDimensionsCount: unsafe extern "system" fn(*const OrtTensorTypeAndShapeInfo, *mut usize) -> *mut OrtStatus
        );
        let get_dims = call!(
            api,
            GetDimensions: unsafe extern "system" fn(*const OrtTensorTypeAndShapeInfo, *mut i64, usize) -> *mut OrtStatus
        );
        let release_type_info = call!(
            api,
            ReleaseTypeInfo: unsafe extern "system" fn(*mut OrtTypeInfo)
        );
        unsafe {
            for index in 0..self.input_names.len() {
                let mut type_info = ptr::null_mut();
                check(get_type_info(self.raw, index, &mut type_info))?;
                let mut tensor_info: *const OrtTensorTypeAndShapeInfo = ptr::null();
                let result = check(cast_tensor(type_info, &mut tensor_info))
                    .and_then(|_| {
                        if tensor_info.is_null() {
                            Err(AsrError::Model(format!("输入 {index} 不是张量")))
                        } else {
                            Ok(())
                        }
                    })
                    .and_then(|_| {
                        let mut dtype = 0i32;
                        check(get_element_type(tensor_info, &mut dtype))?;
                        let mut rank = 0usize;
                        check(get_dims_count(tensor_info, &mut rank))?;
                        let mut dims = vec![0i64; rank];
                        check(get_dims(tensor_info, dims.as_mut_ptr(), rank))?;
                        let shape = dims
                            .into_iter()
                            .map(|dim| if dim > 0 { dim as usize } else { 1 })
                            .collect();
                        Ok(InputSpec { dtype, shape })
                    });
                release_type_info(type_info);
                specs.push(result?);
            }
        }
        self.inputs = specs;
        Ok(())
    }

    /// 按会话输入顺序喂张量，返回全部输出（顺序同会话输出）。
    pub fn run(&self, inputs: &[&Value]) -> Result<Vec<Value>, AsrError> {
        let api = api()?;
        if inputs.len() != self.input_names.len() {
            return Err(AsrError::Model(format!(
                "会话要 {} 个输入，给了 {} 个",
                self.input_names.len(),
                inputs.len()
            )));
        }
        let input_names: Vec<*const c_char> =
            self.input_names.iter().map(|name| name.as_ptr()).collect();
        let output_names: Vec<*const c_char> =
            self.output_names.iter().map(|name| name.as_ptr()).collect();
        let input_values: Vec<*const OrtValue> = inputs.iter().map(|value| value.raw()).collect();
        let mut outputs: Vec<*mut OrtValue> = vec![ptr::null_mut(); self.output_names.len()];
        let status = unsafe {
            let run = call!(
                api,
                Run: unsafe extern "system" fn(*mut OrtSession, *const c_void, *const *const c_char, *const *const OrtValue, usize, *const *const c_char, usize, *mut *mut OrtValue) -> *mut OrtStatus
            );
            run(
                self.raw,
                ptr::null(),
                input_names.as_ptr(),
                input_values.as_ptr(),
                input_values.len(),
                output_names.as_ptr(),
                output_names.len(),
                outputs.as_mut_ptr(),
            )
        };
        if let Err(error) = check(status) {
            for output in outputs {
                if !output.is_null() {
                    drop(Value::from_raw(output));
                }
            }
            return Err(error);
        }
        let mut result = Vec::with_capacity(outputs.len());
        for output in outputs {
            if output.is_null() {
                return Err(AsrError::Runtime("会话返回了空输出".to_owned()));
            }
            result.push(Value::from_raw(output));
        }
        Ok(result)
    }

    /// 读一个自定义元数据项（模型元数据里没有这个键返回 `None`）。
    pub fn metadata(&self, key: &str) -> Result<Option<String>, AsrError> {
        let runtime = runtime()?;
        let api = runtime.api;
        let mut metadata = ptr::null_mut();
        unsafe {
            let get = call!(
                api,
                SessionGetModelMetadata: unsafe extern "system" fn(*const OrtSession, *mut *mut OrtModelMetadata) -> *mut OrtStatus
            );
            check(get(self.raw, &mut metadata))?;
        }
        let key_c =
            CString::new(key).map_err(|_| AsrError::Model(format!("元数据键含空字节：{key}")))?;
        let mut value = ptr::null_mut();
        let result = unsafe {
            let lookup = call!(
                api,
                ModelMetadataLookupCustomMetadataMap: unsafe extern "system" fn(*const OrtModelMetadata, *mut OrtAllocator, *const c_char, *mut *mut c_char) -> *mut OrtStatus
            );
            check(lookup(
                metadata,
                runtime.allocator,
                key_c.as_ptr(),
                &mut value,
            ))
        };
        unsafe {
            call!(
                api,
                ReleaseModelMetadata: unsafe extern "system" fn(*mut OrtModelMetadata)
            )(metadata);
        }
        result?;
        if value.is_null() {
            return Ok(None);
        }
        let text = unsafe { CStr::from_ptr(value).to_string_lossy().into_owned() };
        free_allocator_string(&runtime, value);
        Ok(Some(text))
    }

    /// 用本会话的 CPU 内存信息和形状包一个 f32 输入张量（数据拷进自己持有的 `Vec`）。
    pub fn tensor_f32(&self, shape: &[usize], data: Vec<f32>) -> Result<InputTensor, AsrError> {
        let api = api()?;
        let expected: usize = shape.iter().product();
        if data.len() != expected {
            return Err(AsrError::Model(format!(
                "张量数据 {} 个，形状 {shape:?} 要 {expected} 个",
                data.len()
            )));
        }
        let shape64: Vec<i64> = shape.iter().map(|&dim| dim as i64).collect();
        let mut raw = ptr::null_mut();
        let status = unsafe {
            let create = call!(
                api,
                CreateTensorWithDataAsOrtValue: unsafe extern "system" fn(*const OrtMemoryInfo, *mut c_void, usize, *const i64, usize, i32, *mut *mut OrtValue) -> *mut OrtStatus
            );
            create(
                self.memory_info,
                data.as_ptr() as *mut c_void,
                data.len() * std::mem::size_of::<f32>(),
                shape64.as_ptr(),
                shape64.len(),
                TENSOR_FLOAT32,
                &mut raw,
            )
        };
        check(status)?;
        if raw.is_null() {
            return Err(AsrError::Runtime("创建张量失败".to_owned()));
        }
        Ok(InputTensor {
            value: Some(Value::from_raw(raw)),
            shape: shape64,
            data: TensorData::F32(data),
        })
    }

    /// 同上，i64 输入张量（解码器上下文）。
    pub fn tensor_i64(&self, shape: &[usize], data: Vec<i64>) -> Result<InputTensor, AsrError> {
        let api = api()?;
        let expected: usize = shape.iter().product();
        if data.len() != expected {
            return Err(AsrError::Model(format!(
                "张量数据 {} 个，形状 {shape:?} 要 {expected} 个",
                data.len()
            )));
        }
        let shape64: Vec<i64> = shape.iter().map(|&dim| dim as i64).collect();
        let mut raw = ptr::null_mut();
        let status = unsafe {
            let create = call!(
                api,
                CreateTensorWithDataAsOrtValue: unsafe extern "system" fn(*const OrtMemoryInfo, *mut c_void, usize, *const i64, usize, i32, *mut *mut OrtValue) -> *mut OrtStatus
            );
            create(
                self.memory_info,
                data.as_ptr() as *mut c_void,
                data.len() * std::mem::size_of::<i64>(),
                shape64.as_ptr(),
                shape64.len(),
                TENSOR_INT64,
                &mut raw,
            )
        };
        check(status)?;
        if raw.is_null() {
            return Err(AsrError::Runtime("创建张量失败".to_owned()));
        }
        Ok(InputTensor {
            value: Some(Value::from_raw(raw)),
            shape: shape64,
            data: TensorData::I64(data),
        })
    }

    /// 造一个全零状态张量（第一截编码器用）。
    pub fn zeros(&self, dtype: i32, shape: &[usize]) -> Result<InputTensor, AsrError> {
        let count: usize = shape.iter().product();
        match dtype {
            TENSOR_FLOAT32 => self.tensor_f32(shape, vec![0.0; count]),
            TENSOR_INT64 => self.tensor_i64(shape, vec![0; count]),
            other => Err(AsrError::Model(format!("不支持的输入张量类型：{other}"))),
        }
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        if let Ok(api) = api() {
            unsafe {
                if !self.memory_info.is_null() {
                    call!(
                        api,
                        ReleaseMemoryInfo: unsafe extern "system" fn(*mut OrtMemoryInfo)
                    )(self.memory_info);
                }
                if !self.raw.is_null() {
                    call!(api, ReleaseSession: unsafe extern "system" fn(*mut OrtSession))(
                        self.raw,
                    );
                }
            }
        }
    }
}

enum TensorData {
    F32(#[allow(dead_code)] Vec<f32>),
    I64(#[allow(dead_code)] Vec<i64>),
}

/// 带自己数据缓冲区的输入张量；`value` 先于 `data` 释放（ORT 张量只借用缓冲区）。
pub struct InputTensor {
    value: Option<Value>,
    #[allow(dead_code)]
    shape: Vec<i64>,
    #[allow(dead_code)]
    data: TensorData,
}

impl InputTensor {
    pub fn value(&self) -> &Value {
        self.value.as_ref().expect("tensor value is alive")
    }
}

/// 一个 ORT 张量（输入或输出），释放时归还给运行库。
pub struct Value {
    raw: *mut OrtValue,
}

impl Value {
    fn from_raw(raw: *mut OrtValue) -> Self {
        Self { raw }
    }

    pub fn raw(&self) -> *const OrtValue {
        self.raw
    }

    /// 取出 f32 输出张量：(形状, 扁平数据)。
    pub fn extract_f32(&self) -> Result<(Vec<usize>, Vec<f32>), AsrError> {
        let api = api()?;
        let mut info = ptr::null_mut();
        unsafe {
            let get_info = call!(
                api,
                GetTensorTypeAndShape: unsafe extern "system" fn(*const OrtValue, *mut *mut OrtTensorTypeAndShapeInfo) -> *mut OrtStatus
            );
            check(get_info(self.raw, &mut info))?;
        }
        let result = (|| -> Result<(Vec<usize>, Vec<f32>), AsrError> {
            let get_count = call!(
                api,
                GetDimensionsCount: unsafe extern "system" fn(*const OrtTensorTypeAndShapeInfo, *mut usize) -> *mut OrtStatus
            );
            let get_dims = call!(
                api,
                GetDimensions: unsafe extern "system" fn(*const OrtTensorTypeAndShapeInfo, *mut i64, usize) -> *mut OrtStatus
            );
            let get_len = call!(
                api,
                GetTensorShapeElementCount: unsafe extern "system" fn(*const OrtTensorTypeAndShapeInfo, *mut usize) -> *mut OrtStatus
            );
            let get_data = call!(
                api,
                GetTensorMutableData: unsafe extern "system" fn(*mut OrtValue, *mut *mut c_void) -> *mut OrtStatus
            );
            unsafe {
                let mut rank = 0usize;
                check(get_count(info, &mut rank))?;
                let mut dims = vec![0i64; rank];
                check(get_dims(info, dims.as_mut_ptr(), rank))?;
                let shape: Vec<usize> = dims
                    .into_iter()
                    .map(|dim| if dim > 0 { dim as usize } else { 0 })
                    .collect();
                let mut len = 0usize;
                check(get_len(info, &mut len))?;
                let mut data = ptr::null_mut();
                check(get_data(self.raw, &mut data))?;
                if len > 0 && data.is_null() {
                    return Err(AsrError::Runtime("输出张量数据为空".to_owned()));
                }
                let slice = if len == 0 {
                    &[][..]
                } else {
                    std::slice::from_raw_parts(data as *const f32, len)
                };
                Ok((shape, slice.to_vec()))
            }
        })();
        unsafe {
            call!(
                api,
                ReleaseTensorTypeAndShapeInfo: unsafe extern "system" fn(*mut OrtTensorTypeAndShapeInfo)
            )(info);
        }
        result
    }
}

impl Drop for Value {
    fn drop(&mut self) {
        if let Ok(api) = api() {
            unsafe {
                call!(api, ReleaseValue: unsafe extern "system" fn(*mut OrtValue))(self.raw);
            }
        }
    }
}

/// `CreateSession` 的路径参数：Windows 是 UTF-16（wchar_t），其余平台是 UTF-8 字节。
#[cfg(windows)]
type OrtChar = u16;
#[cfg(not(windows))]
type OrtChar = c_char;

#[cfg(windows)]
fn model_path(path: &Path) -> Vec<OrtChar> {
    use std::os::windows::ffi::OsStrExt;
    path.as_os_str()
        .encode_wide()
        .chain(std::iter::once(0))
        .collect()
}

#[cfg(not(windows))]
fn model_path(path: &Path) -> Vec<OrtChar> {
    use std::os::unix::ffi::OsStrExt;
    // c_char 在 x86_64-linux 是 i8、在 aarch64-linux 是 u8，统一转成 OrtChar
    path.as_os_str()
        .as_bytes()
        .iter()
        .map(|b| *b as OrtChar)
        .chain(std::iter::once(0))
        .collect()
}
