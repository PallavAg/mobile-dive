#[cfg(test)]
mod context_tests {
    use super::*;

    #[test]
    fn freeing_context_relinquishes_the_screen_reader() {
        use ictl_ax::{archive, dtx};
        use tokio::io::AsyncWriteExt;
        let runtime=tokio::runtime::Builder::new_multi_thread().worker_threads(1).enable_all().build().unwrap();
        runtime.block_on(async {
            let (host,mut peer)=tokio::io::duplex(65536);
            let messages=tokio::spawn(async move {
                let _caps=dtx::read_frame(&mut peer).await.unwrap();
                let version=dtx::read_frame(&mut peer).await.unwrap();
                peer.write_all(&dtx::reply(&version,Some(plist::Value::Integer(7u64.into())))).await.unwrap();
                for needed in [true,false] {
                    let frame=dtx::read_frame(&mut peer).await.unwrap();
                    assert_eq!(frame.selector().as_deref(),Some("clientNeedsAccessibility:"));
                    assert_eq!(frame.aux,vec![archive::encode_scalar(plist::Value::Boolean(needed))]);
                }
            });
            let ax=Ax::connect(Box::new(host),Duration::from_secs(1)).await.unwrap();
            let ctx=flight_context_new();
            {
                let mut state=unsafe{&*ctx}.0.lock().unwrap();
                state.runtime=Some(runtime.handle().clone());
                state.ax=Some(ax);
            }
            unsafe{flight_context_free(ctx)};
            tokio::time::timeout(Duration::from_secs(2),messages).await.unwrap().unwrap();
        });
    }

    #[test]
    fn refresh_requires_a_live_device() {
        assert!(!unsafe{flight_refresh_touch(std::ptr::null_mut())});
    }
}
