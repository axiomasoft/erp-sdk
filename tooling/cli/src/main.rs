//! Platform CLI binary entrypoint.

#[tokio::main]
async fn main() {
    let argv: Vec<String> = std::env::args().skip(1).collect();
    let kernel = erp_sdk_cli::CliKernel::new();
    match kernel.dispatch(&argv).await {
        Ok(jcs) => println!("{jcs}"),
        Err(prob) => {
            eprintln!("{prob}");
            std::process::exit(1);
        }
    }
}
