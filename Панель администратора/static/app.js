// Подтверждение опасных действий: <form data-confirm="Текст вопроса">
document.addEventListener("submit", function (e) {
  var msg = e.target.getAttribute("data-confirm");
  if (msg && !window.confirm(msg)) {
    e.preventDefault();
  }
});
// Кнопка «Показать пароль»
document.addEventListener("click", function (e) {
  var t = e.target.closest("[data-toggle-password]");
  if (!t) return;
  var input = document.getElementById(t.getAttribute("data-toggle-password"));
  if (input) input.type = input.type === "password" ? "text" : "password";
});
