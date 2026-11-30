#[path = "../common.rs"]
mod common;
use pulldown_cmark::{html, Options, Parser};

fn main() {
    let options = Options::ENABLE_TABLES | Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TASKLISTS
        | Options::ENABLE_FOOTNOTES | Options::ENABLE_GFM | Options::ENABLE_YAML_STYLE_METADATA_BLOCKS
        | Options::ENABLE_MATH;
    // pulldown-cmark has no bare-URL autolinks and no data-sourcepos output.
    common::run("pulldown-cmark", |text| {
        let mut out = String::with_capacity(text.len() * 3 / 2);
        html::push_html(&mut out, Parser::new_ext(text, options));
        out
    });
}
