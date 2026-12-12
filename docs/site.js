// Put your support e-mail here (one place for every page of the site).
var SUPPORT_EMAIL = "";
document.querySelectorAll('.mail').forEach(function(e){
  e.innerHTML = SUPPORT_EMAIL ? '<a href="mailto:'+SUPPORT_EMAIL+'">'+SUPPORT_EMAIL+'</a>' : 'the developer contact shown on the Google Play listing';
});
