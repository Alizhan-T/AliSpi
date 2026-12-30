"""AliSpi may answer a plain age question for an adult user, and nothing beyond that."""

import asyncio

import pytest

from alispi.sources import browser as br

ASKED = {
    "enter": "<div>This website contains adult material. You must be 18 or older.<button>Enter</button><button>Exit</button></div>",
    "over 18": "<div><h2>Are you 18?</h2><a href='#'>I am over 18</a><a href='https://google.com'>Leave</a></div>",
    "russian": "<div><p>Сайт только для взрослых. Вам есть 18 лет?</p><button>Нет, выйти</button><button>Да, мне есть 18</button></div>",
    "russian enter": "<div><p>Подтвердите, что вам исполнилось 18 лет</p><button>Покинуть сайт</button><button>Войти</button></div>",
    "delayed no first": "<div>Adults only (18+)<button>I am under 18</button><button>I am 18 or older - Enter</button></div>",
    "remember me": "<div>You must be 18+<label><input type=checkbox>Remember</label><button>Yes, I am 18+</button></div>",
    "verify wording": "<div>Are you 21? Please verify your age to continue<button>I am over 21</button><button>I am not</button></div>",
}
LEFT_ALONE = {
    "document": "<div>You must be 18. Verify your age with a passport or face scan.<button>Yes, continue</button></div>",
    "provider": "<div>18+ Verify your age with Yoti<button>Yes, continue</button></div>",
    "date of birth": "<div>Enter your age, 18+<select><option>2000</option></select><button>Enter</button></div>",
    "sign in": "<div>18+ only. Sign in with your password<input type=password><button>Enter</button></div>",
    "russian sign in": "<div>Возраст 18+. Введите логин и пароль<button>Войти</button></div>",
    "captcha": "<div>18+. Prove you are not a robot<iframe></iframe><button>Yes</button></div>",
    "cookies": "<div>We use cookies.<button>Yes, I agree</button></div>",
    "advert": "<div>Hot 18+ games<a href='https://ads.example/x'>Enter now</a></div>",
    "only refusal": "<div>Are you 18?<button>No, I am under 18</button></div>",
    "ordinary": "<article>The city has 18 parks.</article><nav><a href='/login'>Войти</a></nav>" + "<p>text</p>" * 900,
    "hidden": "<div>Are you 18?<button style='display:none'>Yes</button></div>",
}


@pytest.mark.skipif(not br.find_browsers(), reason="no supported browser installed")
def test_answers_only_a_plain_question() -> None:
    from playwright.async_api import async_playwright

    async def answers() -> dict[str, tuple[str | None, str]]:
        out = {}
        async with async_playwright() as pw:
            browser = await pw.chromium.launch(executable_path=next(iter(br.find_browsers().values())), headless=True)
            page = await browser.new_page()
            await page.route("**/*", lambda route: route.fulfill(content_type="text/html", body="<html></html>"))
            for name, body in {**ASKED, **LEFT_ALONE}.items():
                await page.goto("https://site.example/")
                await page.set_content(
                    f"<body>{body}<script>document.addEventListener('click', e => {{ e.preventDefault(); document.title = e.target.innerText }})</script></body>"
                )
                out[name] = (await page.evaluate(br.AGE_GATE_JS), await page.title())
        return out

    found = asyncio.run(answers())
    assert {n: found[n][0] for n in ASKED} == {
        "enter": "Enter", "over 18": "I am over 18", "russian": "Да, мне есть 18", "russian enter": "Войти",
        "delayed no first": "I am 18 or older - Enter", "remember me": "Yes, I am 18+",
        "verify wording": "I am over 21",
    }
    assert all(pressed == title for pressed, title in (found[n] for n in ASKED))
    assert {n: found[n] for n in LEFT_ALONE} == {n: (None, "") for n in LEFT_ALONE}


def test_age_is_not_confirmed_without_the_user() -> None:
    session = br.BrowserSession.__new__(br.BrowserSession)
    br.BrowserSession.__init__(session, None, None, None)
    assert session.confirm_age is False
