[![EN](https://user-images.githubusercontent.com/9499881/33184537-7be87e86-d096-11e7-89bb-f3286f752bc6.png)](https://github.com/r57zone/ShareFiles/) [English](https://github.com/r57zone/ShareFiles/) | ![RU](https://user-images.githubusercontent.com/9499881/27683795-5b0fbac6-5cd8-11e7-929c-057833e01fb1.png) **Русский**

# ShareFiles
Приложение для обмена файлами в локальной сети (LAN) с поддержкой Drag & Drop, сворачиванием в системный трей и проверкой контрольных сумм.


Поддерживаются следующие языки: английский, русский, китайский (упрощённый, традиционный), испанский, португальский (бразильский), французский, немецкий, японский, арабский, итальянский, корейский, турецкий и польский. 

![flag-united-kingdom](https://github.com/user-attachments/assets/8c03c9b8-d154-466f-b9c4-6ea60278d537)
![flag-russia](https://user-images.githubusercontent.com/9499881/27683795-5b0fbac6-5cd8-11e7-929c-057833e01fb1.png)
![flag-china](https://github.com/user-attachments/assets/16848591-2baf-4300-893b-b95d5249a34e)
![flag-spanish](https://github.com/user-attachments/assets/a892b7ce-d83f-4914-9c54-9ba16c9c9e38)
![flag-brazil](https://github.com/user-attachments/assets/f2544579-81df-43b4-94c5-59c569828182)
![flag-french](https://github.com/user-attachments/assets/57f54331-32a3-4146-823c-4aa85a4c6669)
![flag-germany](https://github.com/user-attachments/assets/11066aa3-7c0d-4507-9df1-cad00fe53fad)
![flag-japan](https://github.com/user-attachments/assets/37cfc183-4de7-4d5a-a698-0da1286a6ee1)
![flag-egypt](https://github.com/user-attachments/assets/44399d0f-f05f-4d44-a4ab-13b6d7ded087)
![flag-saudi-arabia](https://github.com/user-attachments/assets/07d7d133-5a21-4bde-8c37-c1ef3772ac91)
![flag-united-arab-emirates](https://github.com/user-attachments/assets/81d3b610-a2f4-44c9-b2ad-20e4d7cfb2b2)
![flag-italy](https://github.com/user-attachments/assets/692490d6-bc53-446f-99b8-bf2becb8ec0d)
![flag-north-korea](https://github.com/user-attachments/assets/5b315a3d-6ce0-4cbb-b7a3-133ef2bcb2c5)
![flag-south-korea](https://github.com/user-attachments/assets/ed3d3778-9193-444a-85fd-ac5dd7bc91c6)
![flag-turkey](https://github.com/user-attachments/assets/b932b6f7-e702-4db2-9993-d0fbf188bbae)
![flag-poland](https://github.com/user-attachments/assets/e94d2b22-8d24-4421-a64a-582e02297e96)

## Скриншоты
![](https://github.com/user-attachments/assets/84e41c7b-a6fd-43b5-aadf-f9a0f06f6674)

## Настройка
1. Распакуйте утилиту в папку `C:\Programs\ShareFiles`.
2. Создайте ярлык на рабочем столе. Если планируете использовать программу постоянно, можно также добавить ярлык в автозагрузку Windows: `%AppData%\Microsoft\Windows\Start Menu\Programs\Startup`.

Для обмена файлами необходимо запустить программу на обоих компьютерах. На компьютере отправителя перетащите нужные файлы или папку в окно программы и выберите компьютер-получатель из списка (предварительно добавив его IP-адрес). После этого начнётся отправка файлов.

Чтобы не выбирать IP-адрес каждый раз, можно запускать программу с параметром `-d <IP>`:

    "C:\Programs\ShareFiles\ShareFiles.exe" -d 192.168.0.2

Чтобы программа не запрашивала подтверждение при получении файлов, добавьте IP-адрес отправителя в настройках.

Для отправки конкретного файла или папки можно использовать параметр `-f <папка/файл>`:

    "C:\Programs\ShareFiles\ShareFiles.exe" -d 192.168.0.2 -f "C:\Folder"

## Загрузка
>Поддерживается Windows XP, 7, 8, 8.1, 10 и 11.

**[Загрузить](https://github.com/r57zone/ShareFiles/releases)**

## Обратная связь
`r57zone@gmail.com`