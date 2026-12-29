use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    task::JoinHandle,
};
pub struct Http {
    pub url: String,
    listener: TcpListener,
}
pub struct Request {
    pub headers: String,
    pub body: Vec<u8>,
    socket: TcpStream,
}
impl Http {
    pub async fn new() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        Self {
            url: format!("http://{}", listener.local_addr().unwrap()),
            listener,
        }
    }
    pub async fn read(&self) -> Request {
        let (mut socket, _) = self.listener.accept().await.unwrap();
        let mut data = vec![];
        loop {
            assert!(socket.read_buf(&mut data).await.unwrap() > 0);
            if let Some(end) = data.windows(4).position(|s| s == b"\r\n\r\n") {
                let headers = String::from_utf8(data[..end].to_vec()).unwrap();
                let length = headers
                    .to_lowercase()
                    .lines()
                    .find_map(|l| l.strip_prefix("content-length: "))
                    .unwrap_or("0")
                    .parse::<usize>()
                    .unwrap();
                if data.len() >= end + 4 + length {
                    return Request {
                        headers,
                        body: data.split_off(end + 4),
                        socket,
                    };
                }
            }
        }
    }
    pub fn serve(self, replies: Vec<(&'static str, Vec<u8>)>) -> JoinHandle<Vec<String>> {
        tokio::spawn(async move {
            let mut requests = vec![];
            for (mime, bytes) in replies {
                let req = self.read().await;
                requests.push(format!(
                    "{}\n{}",
                    req.headers,
                    String::from_utf8_lossy(&req.body)
                ));
                req.reply(mime, &bytes).await;
            }
            requests
        })
    }
}
impl Request {
    pub async fn reply(self, mime: &str, body: &[u8]) {
        self.reply_status("200 OK", mime, body).await;
    }
    pub async fn reply_status(mut self, status: &str, mime: &str, body: &[u8]) {
        let headers = format!(
            "HTTP/1.1 {status}\r\nContent-Type: {mime}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            body.len()
        );
        self.socket.write_all(headers.as_bytes()).await.unwrap();
        self.socket.write_all(body).await.unwrap();
    }
}
