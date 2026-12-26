const samples = path self | path dirname | path join samples
let optionHtml = open -r ($samples | path join options.html)
let review = open -r ($samples | path join review.html)
